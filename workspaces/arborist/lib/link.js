'use strict'

const { dirname } = require('node:path')
const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const slot = require('../../arb-node-slots.cjs')
const Node = require('./node.js')
const relpath = require('./relpath.js')
const rules = call('arb.link', null)

// A link may receive its first override while super() is still connecting
// the graph. Visit each resolved object at most once, even through cycles.
const matches = (scope, start) => {
  const seen = new Set()
  const stack = [start]
  while (stack.length) {
    const node = stack.pop()
    const parent = node.isLink ? node.target : node
    if (seen.has(parent)) {
      continue
    }
    seen.add(parent)
    for (const edge of parent.edgesOut.values()) {
      const step = choose(rules.visit, {
        match: () => scope.getEdgeRule(edge).name === edge.name, target: () => edge.to,
      })
      if (step === 'apply') {
        return true
      }
      if (step === 'push') {
        stack.push(edge.to)
      }
    }
  }
  return false
}

class Link extends Node {
  constructor (options) {
    const { root, realpath, target, parent, fsParent, isStoreLink } = options
    if (!choose(rules.valid, { real: () => realpath, target: () => target, path: () => target.path })) {
      throw new TypeError(rules.missing)
    }
    const base = { ...options, realpath: realpath || target.path }
    const from = choose(rules.origin, {
      root: () => root, parent: () => parent, fs: () => fsParent, target: () => target,
    })
    const owners = {
      root: () => root, parent: () => parent.root, fs: () => fsParent.root, target: () => target.root, none: () => null,
    }
    base.root = owners[from]()
    super(base)
    this.isStoreLink = isStoreLink || false
    const mode = choose(rules.initial, { given: () => target, root: () => this.realpath === this.root.path })
    if (mode === 'given') {
      this.target = target
    } else if (mode === 'root') {
      this.target = this.root
    } else {
      this.target = new Node({ ...options, path: realpath, parent: null, fsParent: null, root: this.root })
    }
  }

  get version () {
    return this.target ? this.target.version : this.package.version || ''
  }

  get target () { return this[slot.target] }
  set target (target) {
    const current = this[slot.target]
    const mode = choose(rules.update, {
      same: () => target === current, next: () => target, located: () => this.path,
    })
    if (mode === 'keep') {
      return
    }
    if (mode === 'remove') {
      if (choose(rules.unlink, { current: () => current, incoming: () => current.linksIn })) {
        current.linksIn.delete(this)
      }
      if (this.path) {
        this[slot.delist]()
        this[slot.target] = null
        this.package = {}
        this[slot.refresh]()
      } else {
        this[slot.target] = null
      }
      return
    }
    if (mode === 'pending') {
      if (target.path) {
        this.realpath = target.path
      } else {
        target.path = target.realpath = this.realpath
      }
      target.root = this.root
      this[slot.target] = target
      target.linksIn.add(this)
      this.package = target.package
      return
    }
    this[slot.delist]()
    this.package = target.package
    this.realpath = target.path
    this[slot.refresh]()
    target.root = this.root
  }

  get resolved () {
    return choose(rules.resolved, { path: () => this.path, real: () => this.realpath })
      ? rules.scheme + relpath(dirname(this.path), this.realpath)
      : null
  }

  // Links derive this value from their target, independent of the manifest.
  set resolved (value) {}

  // Only the target owns dependencies and children.
  [slot.load] () {}
  get children () { return new Map() }
  set children (children) {}
  get isLink () { return true }

  recalculateOutEdgesOverrides () {
    if (choose(rules.forward, { target: () => this.target, rules: () => this.overrides }) &&
        matches(this.overrides, this.target)) {
      this.target.updateOverridesEdgeInAdded(this.overrides)
    }
  }
}

module.exports = Link
