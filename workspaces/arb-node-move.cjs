'use strict'

const { resolve, relative } = require('node:path')
const choose = require('./arb-decision.cjs')
const { call } = require('./arb-client.cjs')
const slot = require('./arb-node-slots.cjs')
const relpath = require('./arborist/lib/relpath.js')
const rules = call('arb.nodeMove', null)

const clearFs = node => {
  if (node.fsParent) {
    node.fsParent.fsChildren.delete(node)
    node[slot.fs] = null
  }
}

module.exports = (debug, treeCheck) => class NodeMove {
  get isLink () { return false }
  get target () { return this }
  set target (n) {
    debug(() => { throw Object.assign(new Error(rules.target), { path: this.path }) })
  }

  [slot.delist] () {
    const root = this.root
    if (!choose(rules.listed, { real: () => root.realpath, path: () => this.path })) {
      return
    }
    root.inventory.delete(this)
    root.tops.delete(this)
    if (root.meta) {
      root.meta.delete(this.path)
    }
    debug(() => {
      if ([...root.inventory.values()].includes(this)) {
        throw new Error(rules.stale)
      }
    })
  }

  [slot.refresh] () {
    const root = this.root
    this.location = relpath(root.realpath, this.path)
    root.inventory.add(this)
    if (root.meta) {
      root.meta.add(this)
    }
  }

  [slot.change] (newPath) {
    this[slot.delist]()
    const origin = this.path
    this.path = newPath
    if (typeof newPath !== 'string') {
      throw new TypeError(newPath == null
        ? `Cannot read properties of ${newPath} (reading 'match')` : 'newPath.match is not a function')
    }
    const naming = call('arb.nodeMove', ['name', newPath])
    if (naming && this.name !== naming[0]) {
      this.name = naming[1]
    }
    if (!this.isLink) {
      this.realpath = newPath
      for (const link of this.linksIn) {
        link[slot.delist]()
        link.realpath = newPath
        link[slot.refresh]()
      }
    }
    for (const child of this.fsChildren) {
      child[slot.change](resolve(newPath, relative(origin, child.path)))
    }
    for (const [name, child] of this.children.entries()) {
      child[slot.change](resolve(newPath, 'node_modules', name))
    }
    this[slot.refresh]()
  }

  get parent () { return this[slot.parent] }
  set parent (next) {
    if (!next) {
      if (this[slot.parent]) {
        this.root = null
      }
      return
    }
    const parent = next.isLink ? next.target : next
    let old
    if (choose(rules.sameParent, {
      self: () => parent === this, current: () => (old = this[slot.parent]) === parent,
    })) {
      return
    }
    const path = resolve(parent.path, 'node_modules', this.name)
    const changed = path !== this.path
    if (old) {
      old.children.delete(this.name)
      this[slot.parent] = null
    }
    clearFs(this)
    if (changed) {
      this[slot.change](path)
    }
    this.root = parent.root
  }

  get fsParent () { return this[slot.fs] }
  set fsParent (next) {
    if (!next) {
      if (this[slot.fs]) {
        this.root = null
      }
      return
    }
    debug(() => {
      let outside
      const message = choose(rules.check, {
        self: () => next === this, samePath: () => next.realpath === this.realpath,
        initial: () => !this[slot.fs], outside: () => (outside = this.realpath.indexOf(next.realpath) !== 0),
      })
      if (message) {
        const error = new Error(message)
        if (outside) {
          Object.assign(error, { path: this.path, realpath: this.realpath,
            fsParent: { path: next.path, realpath: next.realpath } })
        }
        throw error
      }
    })
    const parent = next.isLink ? next.target : next
    if (choose(rules.sameFs, {
      self: () => this === parent, samePath: () => parent.realpath === this.realpath,
      current: () => parent === this[slot.fs],
    })) {
      return
    }
    const prior = this[slot.fs]
    const path = prior ? resolve(parent.path, relative(prior.path, this.path)) : this.path
    if (path === resolve(parent.path, 'node_modules', this.name)) {
      this.parent = parent
      return
    }
    const changed = path !== this.path
    const old = this.parent
    const name = this.name
    if (this.parent) {
      this.parent.children.delete(this.name)
      this[slot.parent] = null
    }
    clearFs(this)
    if (changed) {
      this[slot.change](path)
    }
    if (old) {
      old[slot.reload](name)
    }
    this.root = parent.root
  }

  replaceWith (node) { node.replace(this) }
  replace (node) {
    this[slot.delist]()
    if (node.parent?.children.get(this.name) === node) {
      this.path = resolve(node.parent.path, 'node_modules', this.name)
    } else {
      this.path = node.path
      this.name = node.name
    }
    if (!this.isLink) {
      this.realpath = this.path
    }
    this[slot.refresh]()
    if (!this.isLink) {
      for (const child of node.children.values()) {
        child.parent = this
      }
      if (choose(rules.separate, { link: () => node.isLink, target: () => node.target })) {
        node.target.root = null
      }
    }
    if (!node.isRoot) {
      this.root = node.root
    }
    treeCheck(this)
  }
}
