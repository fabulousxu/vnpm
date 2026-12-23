'use strict'

const { basename, dirname } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const spec = require('./arb-spec.cjs')
const rules = call('arb.nodeInfo', null)

module.exports = debug => class NodeInfo {
  get version () {
    return this.package.version || ''
  }

  get packageName () {
    return this.package.name || null
  }

  get pkgid () {
    const { name = '', version = '' } = this.package
    const root = !!this.isProjectRoot
    const folder = (root && name) ? '' : this.name
    return call('arb.nodeInfo', ['id', root, !!name, folder !== name,
      `${folder}`, `${name}`, `${version}`])
  }

  get globalTop () {
    let global, parent
    const part = choose(rules.global, {
      global: () => (global = this.global), parent: () => (parent = this.parent),
    })
    return part === 'global' ? global : part === 'parent' ? parent : this.parent.isProjectRoot
  }

  get isRegistryDependency () {
    if (!this.edgesIn.size) {
      return false
    }
    for (const edge of this.edgesIn) {
      if (!spec.parse(edge.spec).registry) {
        return false
      }
    }
    return true
  }

  * ancestry () {
    for (let current = this; current; current = current.resolveParent) {
      yield current
    }
  }

  isDescendantOf (node) {
    for (let current = this; current; current = current.resolveParent) {
      if (current === node) {
        return true
      }
    }
    return false
  }

  get isTop () {
    return !this.parent || this.globalTop
  }

  get depth () {
    return this.isTop ? 0 : this.parent.depth + 1
  }

  get top () {
    return this.isTop ? this : this.parent.top
  }

  get isFsTop () {
    return !this.fsParent
  }

  get fsTop () {
    return this.isFsTop ? this : this.fsParent.fsTop
  }

  get resolveParent () {
    return this.parent || this.fsParent
  }

  resolve (name) {
    debug(() => {
      if (typeof name !== 'string' || !name) {
        throw new Error(rules.invalid)
      }
    })
    let child, parent
    const mode = choose(rules.lookup, {
      child: () => (child = this.children.get(name)),
      parent: () => (parent = this.resolveParent),
    })
    return mode === 'child' ? child : mode === 'up' ? parent.resolve(name) : null
  }

  inNodeModules () {
    const path = this.realpath
    const name = this.name
    const scoped = name.charAt(0) === '@'
    const dir = dirname(path)
    const upper = dirname(dir)
    const found = call('arb.nodeInfo', ['container', scoped, name,
      basename(path), basename(dir), basename(upper)])
    return found && (scoped ? dirname(upper) : upper)
  }
}
