'use strict'

const { getHeapStatistics } = require('node:v8')
const { LRUCache } = require('../../arb-hosted.cjs')
const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const heap = Math.floor(getHeapStatistics().heap_size_limit)
const rules = call('arb.packumentCache', heap)

const weight = (item, key, cap) => {
  const tag = choose(rules.band, {
    known: () => item[key], small: () => item[key] < rules.small, medium: () => item[key] < rules.large,
  })
  const value = tag === 'bypass' ? cap : item[key]
  if (Number.isSafeInteger(value) && value >= 0 && value <= Number.MAX_SAFE_INTEGER / 2 &&
      !Object.is(value, -0)) {
    return call('arb.packumentCache', [tag, value])
  }
  // Preserve effects and exceptions for arbitrary JavaScript objects,
  // coercions and numbers outside the exact integer contract.
  if (tag === 'bypass') {
    return value + 1
  }
  return tag === 'double' ? value * 2 : Math.floor(value * 1.5)
}

class PackumentCache extends LRUCache {
  #disposed = new Set()
  #key

  #log (...args) {
    process.emit('log', 'silly', 'packumentCache', ...args)
  }

  constructor ({ heapFactor = 0.25, maxEntryFactor = 0.5, sizeKey = rules.key } = {}) {
    const defaults = heapFactor === 0.25 && maxEntryFactor === 0.5
    const maxSize = defaults ? rules.maxSize : Math.floor(heap * heapFactor)
    const maxEntrySize = defaults ? rules.maxEntrySize : Math.floor(maxSize * maxEntryFactor)
    super({
      maxSize, maxEntrySize,
      sizeCalculation: value => weight(value, sizeKey, maxEntrySize),
      dispose: (value, key) => {
        this.#disposed.add(key)
        this.#log(key, 'dispose')
      },
    })
    this.#key = sizeKey
    this.#log(defaults ? rules.message : `heap:${heap} maxSize:${maxSize} maxEntrySize:${maxEntrySize}`)
  }

  set (key, value, ...args) {
    const disposed = this.#disposed.delete(key)
    this.#log(key, 'set', `size:${value[this.#key]} disposed:${disposed}`)
    return super.set(key, value, ...args)
  }

  has (key, ...args) {
    const found = super.has(key, ...args)
    this.#log(key, found ? rules.hit : rules.miss)
    return found
  }
}

module.exports = PackumentCache
