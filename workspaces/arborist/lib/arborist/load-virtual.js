'use strict'

const { resolve } = require('node:path')
const { call } = require('../../../arb-client.cjs')
const choose = require('../../../arb-decision.cjs')
const { folderName } = require('../../../arb-lock-meta.cjs')
const { normalize } = require('../../../arb-manifest.cjs')
const changed = require('../../../arb-virtual-edges.cjs')
const Shrinkwrap = require('../shrinkwrap.js')
const Node = require('../node.js')
const Link = require('../link.js')
const consistentResolve = require('../consistent-resolve.js')
const relpath = require('../relpath.js')
const calcDepFlags = require('../calc-dep-flags.js')
const treeCheck = require('../tree-check.js')

const rules = call('arb.virtual', null)
const suspect = Symbol.for('flagsSuspect')
const setWorkspaces = Symbol.for('setWorkspaces')

// A missing or broken manifest falls back to the lock. A failed API
// session must propagate even when local metadata is optional.
const manifest = (path, use, fallback) => normalize(path).then(use).catch(error => {
  if (String(error.code).startsWith('EAPI')) {
    throw error
  }
  return fallback()
})

const nodeAt = (arb, loc, pkg, loadOverrides) => {
  const path = resolve(arb.virtualTree ? arb.virtualTree.realpath : arb.path, loc)
  if (!pkg.name) {
    pkg.name = folderName(path)
  }
  return new Node({
    installLinks: arb.installLinks,
    legacyPeerDeps: arb.legacyPeerDeps,
    root: arb.virtualTree,
    path,
    realpath: path,
    integrity: pkg.integrity,
    patched: pkg.patched,
    packageExtensionsApplied: pkg.packageExtensionsApplied,
    npmExtensionApplied: pkg.npmExtensionApplied,
    resolved: consistentResolve(pkg.resolved, arb.path, path),
    pkg,
    loadOverrides,
    extraneous: !!pkg.extraneous,
    devOptional: choose(rules.mixed, {
      devOptional: () => pkg.devOptional, dev: () => pkg.dev, optional: () => pkg.optional,
    }),
    peer: !!pkg.peer,
    optional: !!pkg.optional,
    dev: !!pkg.dev,
  })
}

const connect = async (arb, nodes, location, entry) => {
  const dest = relpath(arb.path, resolve(arb.path, entry.resolved))
  const target = nodes.get(dest)
  call('arb.virtual', ['link', location, dest, !!target])
  const link = new Link({
    installLinks: arb.installLinks,
    legacyPeerDeps: arb.legacyPeerDeps,
    path: resolve(arb.path, location),
    realpath: resolve(arb.path, dest),
    target,
    pkg: target.package,
  })
  for (const flag of rules.copy) {
    link[flag] = target[flag]
  }
  nodes.set(location, link)
  nodes.set(dest, link.target)
  if (!link.target.parent) {
    await manifest(link.realpath, p => { link.target.package = p.content }, () => null)
  }
}

const bundles = nodes => {
  for (const [location, node] of nodes) {
    if (choose(rules.exclude, { root: () => !location, link: () => node.isLink,
      toRoot: () => !node.target.location })) {
      continue
    }
    const { name, parent, package: { inBundle } } = node
    if (!parent) {
      continue
    }
    const pkg = parent.package
    const outside = !pkg.inBundle
    if (choose(rules.bundle, { bundled: () => inBundle, parentOutside: () => outside,
      declared: () => parent.edgesOut.has(node.name) })) {
      if (pkg.bundleDependencies) {
        pkg.bundleDependencies.push(name)
      } else {
        pkg.bundleDependencies = [name]
      }
    }
  }
}

module.exports = Base => class VirtualLoader extends Base {
  #provided

  async loadVirtual (options = {}) {
    if (this.virtualTree) {
      return this.virtualTree
    }
    const opts = { ...this.options, ...options }
    if (choose(rules.reuse, { root: () => opts.root, meta: () => opts.root.meta })) {
      await this.#restore(opts.root.meta, opts.root)
    } else {
      const lock = await Shrinkwrap.load({
        path: this.path, lockfileVersion: this.options.lockfileVersion, resolveOptions: this.options,
      })
      call('arb.virtual', ['open', !!lock.loadedFromDisk, !!opts.root])
      const pkg = await manifest(this.path, p => p.content, () => lock.data.packages[''] || {})
      const { root = await this[setWorkspaces](nodeAt(this, '', pkg, true)) } = opts
      this.#provided = opts.root
      await this.#restore(lock, root)
      root.assertRootOverrides()
    }
    return treeCheck(this.virtualTree)
  }

  async #restore (lock, root) {
    if (this.#provided) {
      this[suspect] = true
    } else {
      root.unsetDepFlags()
    }
    if (changed(lock, root, this.path)) {
      this[suspect] = true
    }
    root.meta = lock
    this.virtualTree = root
    const nodes = new Map([['', root]])
    const links = []
    for (const [loc, entry] of Object.entries(lock.data.packages)) {
      if (loc) {
        if (entry.link) {
          links.push([loc, entry])
        } else {
          nodes.set(loc, nodeAt(this, loc, entry))
        }
      }
    }
    for (const [loc, entry] of links) {
      await connect(this, nodes, loc, entry)
    }
    if (!(lock.originalLockfileVersion >= 2)) {
      bundles(nodes)
    }
    if (this[suspect]) {
      for (const node of nodes.values()) {
        if (choose(rules.reset, { nonRoot: () => !node.isRoot, different: () => node !== this.#provided })) {
          node.resetDepFlags()
        }
      }
      calcDepFlags(this.virtualTree, !this.#provided)
    }
  }
}
