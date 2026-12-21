'use strict'

const { dirname } = require('node:path')
const { call } = require('./bridge.cjs')

// Transport own entries, preserving sparse numeric keys while avoiding
// JSON.stringify's toJSON, BigInt, NaN and undefined conversions.
const pack = value => {
  if (value === null || value === false || value === undefined) {
    return value
  }
  if (typeof value !== 'object') {
    return String(value)
  }
  const entries = Object.create(null)
  for (const key of Object.keys(value)) {
    if (!Array.isArray(value) || (/^(0|[1-9]\d*)$/.test(key) && +key < value.length)) {
      entries[key] = pack(value[key])
    }
  }
  return entries
}

const environment = async (root, path, event, cmd, pkg, base, bins = []) => {
  const paths = Object.create(null)
  for (const k of Object.keys(base)) {
    if (k.toLowerCase() === 'path') {
      paths[k] = base[k]
    }
  }
  const parents = []
  let dir = path
  do {
    parents.push(dir)
    dir = dirname(dir)
  } while (dir !== parents.at(-1))
  const { name, version, config, engines, bin } = pkg
  const fields = pack({ name, version, config, engines, bin })
  const input = [root, process.cwd(), parents, paths, event, cmd, fields]
  const patch = await call('hook.env', bins.length ? [bins, input] : input)
  return { ...base, ...patch }
}

module.exports = environment
