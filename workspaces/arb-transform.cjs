'use strict'

const { isDeepStrictEqual } = require('node:util')
const { callSync } = require('./bridge.cjs')
const { EXTENSION_FIELDS } = require('./arb-selectors.cjs')
const fields = [...EXTENSION_FIELDS]
const run = (...args) => callSync('arb.transform', args)
const EXTENSION_POINT = run('point')
const object = v => v !== null && typeof v === 'object' && !Array.isArray(v)
const type = value => typeof value === 'string' ? '' : object(value) ? {} : null
const shape = value => object(value)
  ? Object.fromEntries(Object.entries(value).map(([k, v]) => [k, type(v)]))
  : null

const transform = (instance, fn, pkg) => {
  const context = {
    log: message => process.emit('log', 'silly', 'npm-extension', message),
    root: instance.root,
    extensionPoint: EXTENSION_POINT,
  }
  let returned
  try {
    returned = Reflect.apply(fn, instance, [structuredClone(pkg), context])
  } catch (e) {
    return run('exception', `${pkg.name}`, `${pkg.version}`, `${e.message}`)
  }
  const name = `${pkg.name}`
  const version = `${pkg.version}`
  if (returned && typeof returned.then === 'function') {
    return run('promise', name, version)
  }
  if (!object(returned)) {
    return run('invalid', name, version)
  }
  const changed = Object.keys(returned).filter(k =>
    !fields.includes(k) && !isDeepStrictEqual(returned[k], pkg[k]))
  const types = {}
  const values = {}
  for (const key of fields) {
    const value = returned[key]
    if (value !== undefined) {
      types[key] = shape(value)
      values[key] = value
    }
  }
  const selected = run('check', name, version, changed, types)
  const next = { ...pkg }
  for (const key of selected) {
    next[key] = values[key]
  }
  return next
}

const isolate = result => result && {
  pkg: structuredClone(result.pkg),
  applied: structuredClone(result.applied),
}

module.exports = { transform, isolate, EXTENSION_POINT }
