'use strict'

const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const { log } = require('./log.cjs')
const decide = (...args) => call('arb.queryMatch', args)
const fold = (value, insensitive) => insensitive ? value.toLowerCase() : value

const matches = (matcher, obj) => {
  const [, key, op, value, insensitive] = matcher
  if (!op) {
    return Boolean(obj[key])
  }
  const pattern = fold(value, insensitive)
  const test = raw => {
    const text = typeof raw === 'number' ? String(raw) : raw
    return typeof text === 'string' && decide('attribute', op, pattern, fold(text, insensitive))
  }
  // find() returns the first *item*. A falsy matching item stops the
  // search even though the predicate used by filter then fails.
  if (Array.isArray(obj[key])) {
    return obj[key].find((item, i) => test(obj[key][i] || ''))
  }
  return test(obj[key] || '')
}

const lookup = (pkg, path, check, first) => {
  if (!path.length) {
    return check(pkg)
  }
  let objects = [pkg]
  for (const key of path) {
    if (key === null) {
      objects = objects.flat()
      continue
    }
    objects = objects.flatMap(o => o[key] || [])
    if (objects.every(o => !o)) {
      return false
    }
    // The semver pseudo-class returns at the first named lookup.
    if (first) {
      return objects.some(check)
    }
  }
  return !first && objects.some(check)
}
const attr = (items, matcher) =>
  items.filter(node => lookup(node.package, matcher[0], obj => matches(matcher, obj), false))

const semver = (items, expr, matcher, fn) => {
  const warning = decide('validate', expr)
  if (warning) {
    log.warn('query', warning)
    return items
  }
  const [path, key, op] = matcher
  const check = obj => {
    if (op && !matches(matcher, obj)) {
      return false
    }
    const value = obj[key]
    return typeof value === 'string' && decide('version', expr, fn, value)
  }
  return items.filter(node => lookup(node.package, path, check, true))
}

const path = (items, value) => items.filter(node => {
  if (!value) {
    return true
  }
  const target = node.realpath.replace(/\\+/g, '/')
  const pattern = resolve(node.root.realpath, value).replace(/\\+/g, '/')
  return decide('path', pattern, target)
})

module.exports = { attr, semver, path }
