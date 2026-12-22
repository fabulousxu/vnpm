'use strict'

const { isDeepStrictEqual } = require('node:util')
const { callSync } = require('./bridge.cjs')
const { EXTENSION_FIELDS } = require('./arb-selectors.cjs')
const fields = [...EXTENSION_FIELDS]

const identity = pkg => pkg._integrity || callSync('arb.changes', ['identity',
  `${pkg._resolved || ''}`, `${pkg.name}`, `${pkg.version || ''}`])

const changes = (before, after) => {
  const checks = {}
  for (const field of fields) {
    const a = before[field] || {}
    const b = after[field] || {}
    const names = new Set([...Object.keys(a), ...Object.keys(b)])
    checks[field] = Object.fromEntries([...names].map(k => [k, isDeepStrictEqual(a[k], b[k])]))
  }
  return callSync('arb.changes', ['changes', checks])
}

module.exports = { changes, identity }
