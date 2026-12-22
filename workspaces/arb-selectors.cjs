'use strict'

const { callSync } = require('./bridge.cjs')
const run = (...args) => callSync('arb.selectors', args)
const EXTENSION_FIELDS = run('fields')

const unwrap = ([ok, value, message, extra]) => {
  if (!ok) {
    throw Object.assign(new Error(message), { code: value, ...extra })
  }
  return value
}

const parseSelector = key => unwrap(typeof key === 'string'
  ? run('key', key)
  : run('invalid', String(JSON.stringify(key))))

const rangeMatches = (range, version) => run('match',
  range === null || typeof range === 'string' ? range : false,
  typeof version === 'string' ? version : false)

// Keep references (including metadata values and accessors) on the JS
// side. Validation needs the structure and deletion sentinels only.
const record = v => v !== null && typeof v === 'object' && !Array.isArray(v)
const entries = (value, map) => record(value)
  ? Object.fromEntries(Object.entries(value).map(([k, v]) => [k, map(v)]))
  : null
const leaf = value => record(value) ? {} :
  value === null || value === false || value === '-' ? value : true
const extension = ext => entries(ext, properties => entries(properties, leaf))

const compile = raw => {
  const refs = []
  const shape = entries(raw, ext => {
    refs.push(ext)
    return extension(ext)
  })
  return unwrap(run('rules', shape)).map(({ key, name, range }, i) =>
    ({ key, name, range, ext: refs[i] }))
}

module.exports = { parseSelector, rangeMatches, compile, unwrap, EXTENSION_FIELDS }
