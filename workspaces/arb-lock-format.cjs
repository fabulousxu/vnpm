'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const plan = rows => call('arb.lockFormat', rows)
const layout = plan(null)
const isRecord = value => !!value && !Array.isArray(value) && typeof value === 'object'

// Let JSON.stringify invoke toJSON and determine whether a field is
// omitted. Cache the sorted view so repeated values and cycles retain
// their identity. Locale collation uses the host's ICU data.
const replacer = preferred => {
  const seen = new Map()
  return (key, value) => {
    if (!isRecord(value)) {
      return value
    }
    if (!seen.has(value)) {
      const pairs = Object.entries(value).sort(([a], [b]) => a.localeCompare(b, 'en'))
      const slots = pairs.map(([name, child]) => {
        const rank = preferred.indexOf(name)
        return [isRecord(child), rank < 0 ? preferred.length : rank]
      })
      const sorted = {}
      for (const i of plan(slots)) {
        const [name, child] = pairs[i]
        sorted[name] = child
      }
      seen.set(value, sorted)
    }
    return seen.get(value)
  }
}

module.exports = (state, preferred, options = {}) => {
  const data = state.toJSON()
  const { format = true } = options
  const fallback = state.indent || 2
  const mode = choose(layout, { infer: () => format === true, formatted: () => format })
  const space = mode === 'infer' ? fallback : mode === 'compact' ? 0 : format
  const newline = format ? state.newline || '\n' : ''
  const body = JSON.stringify(data, replacer(preferred), space)
  return (body + (space ? '\n' : '')).replace(/\n/g, newline)
}
