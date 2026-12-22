'use strict'

const { createHash } = require('node:crypto')
const { callSync } = require('./bridge.cjs')

const property = key => key.isWellFormed() ? key
  : [key.split('').map(c => c.charCodeAt(0)), JSON.stringify(key)]

const encode = value => {
  if (Array.isArray(value)) {
    return ['array', value.map(encode)]
  }
  if (value && typeof value === 'object') {
    // Observe JS accessors in sorted order. Lean orders the actual
    // serialized entries by UTF-16 code units independently.
    return ['object', Object.keys(value).sort().map(k => [property(k), encode(value[k])])]
  }
  return JSON.stringify(value) ?? null
}

const canonicalStringify = val => callSync('arb.canonical', encode(val)) ?? undefined

const canonicalHash = val => {
  const result = callSync('arb.canonicalHash', encode(val))
  if (result === null) {
    // Preserve the host TypeError and code for a non-string top-level input.
    createHash('sha512').update(undefined)
  }
  return result
}

module.exports = { canonicalHash, canonicalStringify }
