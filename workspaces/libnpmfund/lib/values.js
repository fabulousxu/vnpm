'use strict'

const { URL } = require('node:url')
const { callSync } = require('../../bridge.cjs')

const slot = (value, parse) => {
  const type = Array.isArray(value) ? 'array' : typeof value === 'string' ? 'string' : 'other'
  if (parse && value && type !== 'array') {
    try {
      const target = new URL(value.url || value)
      return [type, target.protocol, Boolean(target.host)]
    } catch {
      // The npm API treats conversion and URL parsing errors alike.
    }
  }
  return [type, '', false]
}

const apply = (items, action) => {
  const one = (step, i) => {
    switch (step) {
      case 'wrap': return { url: items[i] }
      case 'reuse': return items[i]
      case 'hole': return undefined
      default: throw new Error('Invalid funding operation')
    }
  }
  if (!Array.isArray(action)) {
    return action === null ? undefined : one(action, 0)
  }
  const out = new Array(action.length)
  for (let i = 0; i < action.length; i++) {
    if (action[i] !== 'hole') {
      out[i] = one(action[i], i)
    }
  }
  return out
}

function normalizeFunding (funding) {
  const items = [].concat(funding)
  const data = [Array.isArray(funding), Boolean(funding), items.map(value => slot(value, false))]
  return apply(items, callSync('fund.normalizeFunding', data))
}

function isValidFunding (funding) {
  // Preserve JavaScript's sparse iteration and short circuit. Even
  // reading the next array slot can invoke a user-defined getter.
  if (Array.isArray(funding)) {
    return funding.every(value => callSync('fund.isValidFunding', [true, true, [slot(value, true)]]))
  }
  return callSync('fund.isValidFunding', [false, Boolean(funding), [slot(funding, true)]])
}

module.exports = { normalizeFunding, isValidFunding, apply, slot }
