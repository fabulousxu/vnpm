'use strict'

const { join, normalize, resolve, sep } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { names, parents, installed } = require('./arb-actual-paths.cjs')
const { normalize: manifest } = require('./arb-manifest.cjs')
const realpath = require('./arborist/lib/realpath.js')
const Node = require('./arborist/lib/node.js')
const Link = require('./arborist/lib/link.js')

const rules = call('arb.actual', null)
const store = [sep, installed, sep, rules.storeDir, sep].join('')
const concrete = node => choose(rules.reuse, { cached: () => node, concrete: () => !node.dummy })
const tolerate = error => {
  if (String(error?.code).startsWith('EAPI')) {
    throw error
  }
}

// One scanner per load, with separate caches for object aliases, paths
// already walked and potential filesystem parents of linked targets.
module.exports = class Scan {
  #nodes = new Map()
  #visited = new Set()
  #tops = new Set()
  #owner
  #filter

  constructor (arb, filter) {
    this.#owner = arb
    this.#filter = filter
  }

  real (path) {
    return realpath(path, this.#owner[Symbol.for('realpathCache')], this.#owner[Symbol.for('statCache')])
  }

  node (params) {
    if (!params.parent) {
      this.#tops.add(params.realpath)
    }
    return new Node(params)
  }

  async link (params) {
    const file = params.realpath
    this.#tops.add(file)
    const target = this.#nodes.get(file)
    const link = new Link({ ...params, target })
    if (!target) {
      this.#nodes.set(file, link.target)
      await this.walk(link.target)
    }
    return link
  }

  async read ({ path, parent, root, real, loadOverrides, useRootOverrides }) {
    if (!real) {
      try {
        real = await this.real(path)
      } catch (error) {
        tolerate(error)
        return new Node({ error, path, realpath: path, parent, root, loadOverrides })
      }
    }
    const cached = this.#nodes.get(path)
    if (concrete(cached)) {
      cached.parent = parent
      return cached
    }
    const params = {
      installLinks: this.#owner.installLinks,
      legacyPeerDeps: this.#owner.legacyPeerDeps,
      path,
      realpath: real,
      parent,
      root,
      loadOverrides,
      isInStore: choose(rules.store, {
        other: () => path !== this.#owner.path, underStore: () => real.includes(store),
      }),
    }
    try {
      const { content } = await manifest(real)
      params.pkg = content
      if (choose(rules.inherit, { workspace: () => useRootOverrides, overrides: () => root.overrides })) {
        params.overrides = root.overrides.getNodeRule({ name: content.name, version: content.version })
      }
    } catch (error) {
      tolerate(error)
      if (error.code === 'EJSONPARSE') {
        error.path = join(real, 'package.json')
      }
      params.error = error
    }
    const node = normalize(path) === real ? this.node(params) : await this.link(params)
    this.#nodes.set(path, node)
    return node
  }

  async #children (node) {
    const dir = resolve(node.realpath, installed)
    try {
      const keys = await names(dir, true)
      const selected = keys.filter(name => this.#filter.call(this.#owner, node, name))
      return Promise.all(selected.map(name => this.read({ path: resolve(dir, name), parent: node })))
    } catch (error) {
      // Like loadActual, a failed directory read yields no children.
      // Rejections from loading individual children still reach the caller.
      tolerate(error)
    }
  }

  async walk (node) {
    if (choose(rules.visit, {
      ordinary: () => !node.isLink, unseen: () => !this.#visited.has(node.target.realpath),
    })) {
      this.#visited.add(node.target.realpath)
      await this.#children(node.target)
      const children = [...node.target.children.entries()].filter(([, kid]) => !this.#visited.has(kid.realpath))
      return Promise.all(children.map(([, kid]) => this.walk(kid)))
    }
  }

  async targets (tree) {
    const pending = []
    if (tree.workspaces && tree.workspaces.size) {
      for (const path of tree.workspaces.values()) {
        if (!this.#nodes.has(path)) {
          pending.push(this.read({ path, root: tree, useRootOverrides: true }).then(node => this.walk(node)))
        }
      }
    }
    await Promise.all(pending)
  }

  attach () {
    for (const path of this.#tops) {
      const node = this.#nodes.get(path)
      if (choose(rules.orphan, {
        found: () => node, top: () => !node.parent, unattached: () => !node.fsParent,
      })) {
        const parent = parents(path).find(p => this.#nodes.has(p))
        if (parent) {
          node.fsParent = this.#nodes.get(parent)
        }
      }
    }
  }

  // A synthetic parent admits just the requested child. It must not
  // trigger a recursive scan of unrelated packages above a link target.
  #missing (dir, name, root, pending) {
    if (!this.#nodes.has(dir)) {
      this.#nodes.set(dir, new Node({ path: dir, root, dummy: true }))
    }
    const parent = this.#nodes.get(dir)
    if (parent.dummy) {
      const path = normalize(dir + '/' + installed + '/' + name)
      if (!concrete(this.#nodes.get(path))) {
        pending.push(this.read({ path, parent, root }).then(node => this.walk(node)))
      }
    }
  }

  async find (tree) {
    const entries = new Map()
    for (const node of tree.inventory.values()) {
      const pending = []
      let search
      for (const [name, edge] of node.edgesOut.entries()) {
        if (choose(rules.resolved, { exists: () => edge.to,
          concrete: () => !edge.to.dummy, direct: () => edge.to.parent === node })) {
          continue
        }
        search ??= parents(node.realpath, this.#owner.path)
        for (const dir of search) {
          if (!entries.has(dir)) {
            const list = await names(dir + '/' + installed, false).catch(error => {
              tolerate(error)
              return []
            })
            entries.set(dir, list)
          }
          if (entries.get(dir).includes(name)) {
            this.#missing(dir, name, node.root, pending)
            break
          }
        }
      }
      await Promise.all(pending)
    }
  }
}
