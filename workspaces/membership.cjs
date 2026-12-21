'use strict'

const { callSync } = require('./bridge.cjs')
const { applyRequest } = require('./request.cjs')

// Match aproba's JavaScript type tests without serializing caller objects,
// credentials, functions or user-provided toJSON methods.
const describe = value => {
  if (value === null) {
    return 'null'
  }
  switch (typeof value) {
    case 'string': return ['string', value]
    case 'number':
    case 'function':
    case 'boolean':
    case 'undefined': return typeof value
    case 'object':
      if (Array.isArray(value)) {
        return 'array'
      }
      if (typeof value.hasOwnProperty !== 'function') {
        return 'badObject'
      }
      if (value.hasOwnProperty('callee')) {
        return 'array'
      }
      return value instanceof Error ? 'error' : 'object'
    default: return 'any'
  }
}

const membership = (name, args) => {
  const empty = name === 'org.set' && typeof args[2] === 'object' && Object.keys(args[3]).length === 0
  const input = args.map(describe)
  return applyRequest(callSync('membership.plan', [name, input, empty]), args)
}

module.exports = { membership }
