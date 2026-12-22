'use strict'

const { callSync } = require('./bridge.cjs')
const { unwrap } = require('./arb-selectors.cjs')

const request = (selectors, name, version, probe) => {
  if (typeof name !== 'string') {
    return probe ? false : null
  }
  const rows = selectors.map(r => [r.key, r.name, r.range])
  const text = typeof version === 'string' ? version : ''
  const result = callSync('arb.match', [probe, rows, name, text])
  if (probe) {
    return result
  }
  if (!result[0]) {
    // The only non-string versions reaching this case are collisions
    // between manually edited name-only selectors.
    if (typeof version !== 'string') {
      result[3].version = version
      result[2] = result[2].replace(name + '@:', () => name + '@' + version + ':')
    }
    unwrap(result)
  }
  return result[1] === null ? null : selectors[result[1]]
}

const wouldMatch = (selectors, name, version) => request(selectors, name, version, true)
const match = (selectors, name, version) => request(selectors, name, version, false)

module.exports = { wouldMatch, match }
