'use strict'

const { callSync } = require('./bridge.cjs')
const { EXTENSION_FIELDS, unwrap } = require('./arb-selectors.cjs')
const fields = [...EXTENSION_FIELDS]

const map = (data, f) => Object.fromEntries(Object.entries(data).map(([k, v]) => [k, f(v)]))
const project = (field, values, f) => field === 'peerDependenciesMeta'
  ? map(values, meta => map({ ...meta }, f)) : map(values, f)

const applyRule = (pkg, { key, ext }) => {
  const next = { ...pkg }
  const slots = []
  const add = value => slots.push(value) - 1
  const read = id => {
    if (!Number.isSafeInteger(id) || id < 0 || id >= slots.length) {
      throw Object.assign(new Error('Invalid dependency slot'), { code: 'EAPIPROTOCOL' })
    }
    return slots[id]
  }
  const prior = {}
  const additions = {}
  for (const field of fields) {
    const current = pkg[field]
    if (current && typeof current === 'object') {
      prior[field] = project(field, current, add)
    }
    if (ext[field]) {
      additions[field] = project(field, ext[field], add)
    }
  }
  const value = unwrap(callSync('arb.apply', [key, prior, additions]))
  for (const [field, merged] of Object.entries(value.pkg)) {
    // Object.fromEntries defines an own property, even for __proto__.
    next[field] = project(field, merged, read)
  }
  return { pkg: next, applied: value.applied }
}

module.exports = { applyRule }
