'use strict'

const { resolve } = require('node:path')
const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const CaseInsensitiveMap = require('./case-insensitive-map.js')
const rules = call('arb.isolated', null)

const allocate = {
  list: () => [], names: () => new CaseInsensitiveMap(), set: () => new Set(), map: () => new Map(),
  metadata: () => ({ loadedFromDisk: false }), null: () => null, false: () => false,
}

class IsolatedNode {
  constructor (source) {
    for (const [key, init] of rules.initial) {
      Object.defineProperty(this, key, {
        value: allocate[init](), writable: true, enumerable: true, configurable: true,
      })
    }
    for (const key of rules.direct) {
      this[key] = source[key]
    }
    this.realpath = this.isLink ? resolve(source.realpath) : this.path
    for (const [key, rule] of rules.options) {
      const mode = choose(rule, { [key]: () => source[key] })
      if (mode !== 'keep') {
        this[key] = mode === 'true' ? true : source[key]
      }
    }
  }

  get isRoot () { return this.root === this }
  get isProjectRoot () { return false }
  get inDepBundle () { return false }
  get isLink () { return false }
  get isTop () { return !this.parent }
  get global () { return false }
  get globalTop () { return false }
  set target (value) {}
  get target () { return this }
  getBundler () { return null }

  get hasInstallScript () {
    const { hasInstallScript, scripts } = this.package
    const { install, preinstall, postinstall } = scripts || {}
    return choose(rules.scripts, {
      declared: () => hasInstallScript, install: () => install,
      preinstall: () => preinstall, postinstall: () => postinstall,
    })
  }

  get packageName () { return this.package.name || null }
  get version () { return this.package.version }
}

class IsolatedLink extends IsolatedNode {
  #target
  isStoreLink = false

  constructor (source) {
    super(source)
    this.#target = source.target
    if (source.isStoreLink) {
      this.isStoreLink = true
    }
  }

  get isLink () { return true }
  set target (value) { this.#target = value }
  get target () { return this.#target }
}

module.exports = { IsolatedNode, IsolatedLink }
