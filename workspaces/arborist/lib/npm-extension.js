'use strict'

const { initialize, load } = require('../../arb-loader.cjs')
const { discover, hasExtensionFile } = require('../../arb-discovery.cjs')
const { hashFile } = require('../../arb-hash.cjs')
const { transform, isolate, EXTENSION_POINT } = require('../../arb-transform.cjs')
const { changes, identity } = require('../../arb-changes.cjs')

class NpmExtension {
  #cache = new Map()
  #transform

  constructor (options = {}) {
    initialize(this, options)
  }

  async load () {
    const fn = await load(this)
    if (fn) {
      this.#transform = fn
    }
  }

  apply (pkg, { memoize = true } = {}) {
    if (!this.#transform || !pkg?.name) {
      return null
    }
    const key = identity(pkg)
    if (this.#cache.has(key)) {
      return isolate(this.#cache.get(key))
    }
    const next = transform(this, this.#transform, pkg)
    const applied = changes(pkg, next)
    const result = applied && { pkg: next, applied }
    if (memoize) {
      this.#cache.set(key, result)
    }
    return isolate(result)
  }
}

module.exports = Object.assign(NpmExtension, {
  NpmExtension, discover, hasExtensionFile, hashFile, EXTENSION_POINT,
})
