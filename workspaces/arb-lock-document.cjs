'use strict'

const { call } = require('./arb-client.cjs')
const JSONParseError = require('./json-parse-error.cjs')
const newline = Symbol.for('newline')
const indent = Symbol.for('indent')
const plan = data => call('arb.lockDocument', data)

const parse = raw => {
  let result
  try {
    result = JSON.parse(raw.replace(/^\uFEFF/, ''))
  } catch (error) {
    throw new JSONParseError(error, plan([raw, false]))
  }
  if (result && typeof result === 'object') {
    const style = plan([raw, true])
    result[newline] = style[0]
    result[indent] = style[1]
  }
  return result
}

const object = value => value && typeof value === 'object'

// A missing replacement or removal copies the first incompatible branch.
// Keep undefined properties and array holes observable to the caller.
const copy = (to, from, path) => {
  for (const key of path) {
    if (object(to[key]) && object(from[key]) && Array.isArray(to[key]) === Array.isArray(from[key])) {
      to = to[key]
      from = from[key]
    } else {
      to[key] = from[key]
      return
    }
  }
}

const apply = (ours, theirs, [op, path]) => {
  let dest = theirs
  let source = ours
  for (const key of path.slice(0, -1)) {
    if (!object(dest)) {
      return copy(theirs, ours, path)
    }
    if (!Object.hasOwn(dest, key)) {
      dest[key] = {}
    }
    dest = dest[key]
    source = source?.[key]
  }
  const last = path.at(-1)
  if (!object(dest) || (op !== 'add' && !Object.hasOwn(dest, last))) {
    return copy(theirs, ours, path)
  }
  if (op === 'remove') {
    if (Array.isArray(dest)) {
      dest.splice(last, 1)
    } else {
      delete dest[last]
    }
  } else {
    dest[last] = source[last]
  }
}

module.exports = input => {
  const raw = input.toString().replace(/^\uFEFF/, '')
  const parts = plan(raw)
  if (!parts) {
    return parse(raw)
  }
  const [base, ours, theirs] = parts.map(parse)
  const changes = plan(['merge', base, ours])
  if (typeof changes === 'string') {
    throw new Error(changes)
  }
  for (const change of changes) {
    apply(ours, theirs, change)
  }
  return theirs
}

// Package manifests share the parser but never the lockfile conflict merge.
module.exports.parse = parse
