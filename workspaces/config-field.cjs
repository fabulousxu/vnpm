'use strict'

const { resolve } = require('node:path')
const { call: callSync } = require('./config-client.cjs')
const { expand } = require('./config-text.cjs')
const types = require('./config/lib/type-defs.js')
const umask = require('./config/lib/umask.js')

const flags = (definition, element, platform) => {
  const members = new Set([].concat(definition))
  return [members.has(types.path.type), members.has(Boolean), members.has(String),
    members.has(types.Umask.type), members.has(Number), members.has(Date),
    !element && members.has(Array), platform === 'win32']
}

const plan = rows => callSync('config.fields', rows)

const convert = ([mode, parts, path], env, home, list) => {
  switch (mode) {
    case 'list': return list(parts)
    case 'undefined': return undefined
    case 'literal': return parts
  }
  let value = expand(parts, env)
  if (mode === 'date') {
    return new Date(value)
  }
  if (path) {
    const user = value.startsWith('~/') || (path === 'win32' && value.startsWith('~\\'))
    value = user && home ? resolve(home, value.slice(2)) : resolve(value)
  }
  if (mode === 'mask') {
    try {
      return umask.parse(value)
    } catch (error) {
      if (error.code?.startsWith('EAPI')) {
        throw error
      }
      // Validation receives the invalid text and issues the warning.
      return value
    }
  }
  return mode === 'number' && !isNaN(value) ? +value : value
}

// Only pure plans are batched. Resolve accessors, environment references,
// and JS conversions one field at a time, in the source's original order.
const active = new WeakMap()
const batch = (opts, entries, fn) => {
  const keys = []
  const rows = []
  for (const [key, input] of entries) {
    if (typeof input === 'string' && !key.includes('${')) {
      const type = Object.getOwnPropertyDescriptor(opts.types, key)
      if (type && Object.hasOwn(type, 'value')) {
        const value = type.value
        if (Array.isArray(value) && Object.values(Object.getOwnPropertyDescriptors(value))
          .some(property => !Object.hasOwn(property, 'value'))) {
          continue
        }
        keys.push(key)
        rows.push([...flags(value, false, opts.platform), input])
      }
    }
  }
  if (rows.length < 2) {
    return fn()
  }
  const results = plan(rows)
  const previous = active.get(opts)
  active.set(opts, new Map(keys.map((k, i) => [k, [rows[i], results[i]]])))
  try {
    return fn()
  } finally {
    if (previous) {
      active.set(opts, previous)
    } else {
      active.delete(opts)
    }
  }
}

const instruction = (opts, key, row) => {
  const hit = active.get(opts)?.get(key)
  return hit && row.every((v, i) => hit[0][i] === v) ? hit[1] : plan([row])[0]
}

module.exports = { flags, batch, instruction, convert }
