'use strict'

const { dirname, resolve } = require('node:path')
const slot = require('./arb-node-slots.cjs')
const { initialize, prepare, unlink } = require('./arb-node-data.cjs')
const relpath = require('./arborist/lib/relpath.js')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.nodeRoot', null)
const childLocation = (location, name) => call('arb.nodeRoot', ['child', `${location}`, `${name}`])

const construct = (node, options, Node) => {
  const { parent, fsParent, root, children, fsChildren } = initialize(node, options)
  node[slot.parent] = null
  node.parent = parent || null
  node[slot.fs] = null
  node.fsParent = fsParent || null
  if (choose(rules.byRoot, { noParent: () => !parent, noFs: () => !fsParent })) {
    node.root = root || null
  }
  if (children) {
    for (const child of children) {
      new Node({ ...child, parent: node })
    }
  }
  if (fsChildren) {
    for (const child of fsChildren) {
      new Node({ ...child, fsParent: node })
    }
  }
  node[slot.load]()
}

const detach = (node, root) => {
  if (choose(rules.detach, { parent: () => node.parent, foreign: () => node.parent.root !== root })) {
    node.parent.children.delete(node.name)
    node[slot.parent] = null
  }
  if (choose(rules.detach, { parent: () => node.fsParent, foreign: () => node.fsParent.root !== root })) {
    node.fsParent.fsChildren.delete(node)
    node[slot.fs] = null
  }
}

const ancestors = function * (dir) {
  let path = resolve(dir)
  for (;;) {
    yield path
    const next = dirname(path)
    if (path === next) {
      return
    }
    path = next
  }
}

const attach = (node, root, debug) => {
  for (const path of ancestors(dirname(node.path))) {
    if (path === node.path) {
      continue
    }
    const location = relpath(root.realpath, path)
    const parent = root.inventory.get(location)
    if (!parent) {
      continue
    }
    if (parent.isLink) {
      debug(() => {
        throw Object.assign(new Error(rules.parentLink), {
          path: node.path, parent: parent.path, parentReal: parent.realpath,
        })
      })
      continue
    }
    const child = childLocation(location, node.name)
    if (node.location === child) {
      const existing = parent.children.get(node.name)
      if (choose(rules.insert, { child: () => existing, different: () => existing !== node })) {
        existing.root = null
      }
      if (node.parent) {
        node.parent.children.delete(node.name)
        node.parent[slot.reload](node.name)
      }
      parent.children.set(node.name, node)
      node[slot.parent] = parent
      if (!node.isLink) {
        parent[slot.reload](node.name)
      }
    } else {
      if (node.fsParent) {
        node.fsParent.fsChildren.delete(node)
      }
      parent.fsChildren.add(node)
      node[slot.fs] = parent
    }
    break
  }
  if (node.parent) {
    root.tops.delete(node)
  } else {
    root.tops.add(node)
  }
}

const adopt = (node, root) => {
  const dir = childLocation(node.location, '')
  for (const child of root.tops) {
    const ordinary = child.location === dir + child.name
    const fs = choose(rules.adoptFs, {
      below: () => dirname(child.path).startsWith(node.path), different: () => child !== node,
      orphan: () => !child.parent, missing: () => !child.fsParent, here: () => child.fsParent === node,
      closer: () => dirname(node.path).startsWith(child.fsParent.path),
    })
    const mode = choose(rules.adopt, { ordinary: () => ordinary, fs: () => fs, link: () => node.isLink })
    if (mode === 'keep') {
      continue
    }
    if (mode === 'release') {
      child.root = null
      continue
    }
    if (child.fsParent) {
      child.fsParent.fsChildren.delete(child)
    }
    child[slot.fs] = null
    if (mode === 'child') {
      node.children.set(child.name, child)
      child[slot.parent] = node
      root.tops.delete(child)
    } else {
      node.fsChildren.add(child)
      child[slot.fs] = node
    }
  }
}

const pair = (link, target) => {
  link[slot.target] = target
  link[slot.pkg] = target.package
  target.linksIn.add(link)
  if (link.parent) {
    link.parent[slot.reload](link.name)
  }
}

const reconnect = (node, root, debug) => {
  for (const other of root.inventory.query('realpath', node.realpath)) {
    if (other === node) {
      continue
    }
    debug(() => {
      if (other.root !== root) {
        throw new Error(rules.foreign)
      }
    })
    const mode = choose(rules.counterpart, { link: () => node.isLink, otherLink: () => other.isLink })
    if (mode === 'target') {
      const target = other.target
      pair(node, target)
      break
    }
    if (mode === 'attach') {
      pair(other, node)
    } else {
      debug(() => {
        throw Object.assign(new Error(rules.duplicate), {
          path: node.path, realpath: node.realpath, root: root.realpath,
        })
      })
    }
  }
}

// Break references to the old tree for the entire family before any
// recursive attachment. Identity and insertion order matter here.
const migrate = (node, root) => {
  for (const edge of node.edgesIn) {
    if (edge.from.root !== root) {
      edge.reload()
    }
  }
  for (const edge of node.edgesOut.values()) {
    if (choose(rules.reload, { unresolved: () => !edge.to, foreign: () => edge.to.root !== root })) {
      edge.reload()
    }
  }
  const family = new Set([...node.fsChildren, ...node.children.values(), ...node.inventory.values()]
    .filter(child => child !== node))
  for (const child of family) {
    if (child.root !== root) {
      child[slot.delist]()
      child[slot.parent] = null
      node.children.delete(child.name)
      child[slot.fs] = null
      node.fsChildren.delete(child)
      unlink(child)
    }
  }
  for (const child of family) {
    if (child.root !== root) {
      child.root = root
    }
  }
}

const create = (debug, treeCheck) => class NodeRoot {
  get root () { return slot.roots.get(this) || this }
  set root (root) {
    while (root && root.root !== root) {
      root = root.root
    }
    root = root || this
    this[slot.delist]()
    if (!prepare(this, root)) {
      return
    }
    const { target } = this
    if (this.isLink) {
      if (target) {
        target.linksIn.delete(this)
        if (target.root === this) {
          target[slot.delist]()
        }
      }
      this[slot.target] = null
    }
    detach(this, root)
    if (root === this) {
      this[slot.refresh]()
    } else {
      const current = root.inventory.get(relpath(root.realpath, this.path))
      if (current) {
        current.root = null
      }
      slot.roots.set(this, root)
      this[slot.refresh]()
      attach(this, root, debug)
      adopt(this, root)
      reconnect(this, root, debug)
    }
    migrate(this, root)
    if (choose(rules.moveTarget, {
      link: () => this.isLink, original: () => target, lost: () => !this.target, otherRoot: () => root !== this,
    })) {
      target.root = root
    }
    treeCheck(this)
    if (this !== root) {
      treeCheck(root)
    }
  }
}

module.exports = { construct, create }
