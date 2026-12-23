'use strict'

// Do not evaluate getters or construct a package manager to inspect
// prototypes. Build each table in a fresh process using a single tree.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const { EventEmitter } = require('node:events')
const stop = new Set([Object.prototype, Function.prototype, EventEmitter.prototype, EventEmitter])
const keyOf = key => {
  if (typeof key === 'string') {
    return 'str:' + key
  }
  const id = Symbol.keyFor(key)
  if (id !== undefined) {
    return 'sym:' + id
  }
  for (const name of Object.getOwnPropertyNames(Symbol)) {
    if (Symbol[name] === key) {
      return 'builtin:' + name
    }
  }
  return null
}
const callable = f => {
  if (typeof f !== 'function') {
    return null
  }
  return {
    kind: /^class\s/.test(Function.prototype.toString.call(f)) ? 'Class' : f.constructor.name,
    length: f.length, name: f.name, prototype: Object.hasOwn(f, 'prototype'),
  }
}
const describe = object => {
  const ids = new Map()
  const describeValue = v => {
    if ((typeof v === 'object' && v !== null) || typeof v === 'function') {
      if (!ids.has(v)) {
        ids.set(v, ids.size)
      }
      return { type: typeof v, alias: ids.get(v), callable: callable(v) }
    }
    if (typeof v === 'symbol') {
      return { type: 'symbol', value: keyOf(v) }
    }
    return { type: typeof v, value: v }
  }
  const table = object => {
    const layers = []
    let cursor = object
    for (; cursor && !stop.has(cursor); cursor = Object.getPrototypeOf(cursor)) {
      const result = new Map()
      for (const key of Reflect.ownKeys(cursor)) {
        const id = keyOf(key)
        if (id === null) {
          continue
        }
        const d = Object.getOwnPropertyDescriptor(cursor, key)
        result.set(id, {
          enumerable: d.enumerable, configurable: d.configurable,
          ...('value' in d
            ? { value: describeValue(d.value), writable: d.writable }
            : { get: describeValue(d.get), set: describeValue(d.set) }),
        })
      }
      layers.push({ owner: callable(cursor), members: Object.fromEntries(result), order: [...result.keys()] })
    }
    const boundary = cursor === undefined ? 'absent' : cursor === null ? 'null' : [...stop].indexOf(cursor)
    return { boundary, layers }
  }
  // Keep layer boundaries and order even for non-enumerable methods.
  // Repeated IDs identify aliases within the same workspace export.
  const surface = value => ({
    value: describeValue(value), keys: Object.keys(value),
    entries: table(value), prototype: table(value.prototype),
  })
  const output = { ...surface(object), sub: {} }
  for (const key of Reflect.ownKeys(object)) {
    const item = Object.getOwnPropertyDescriptor(object, key).value
    const id = keyOf(key)
    if (id !== null && item !== object && typeof item === 'function') {
      output.sub[id] = surface(item)
    }
  }
  return output
}
const records = {}
for (const entry of fs.readdirSync('workspaces', { withFileTypes: true })) {
  if (entry.isFile()) {
    assert(entry.name.endsWith('.cjs'))
    continue
  }
  assert(entry.isDirectory())
  const folder = path.resolve('workspaces', entry.name)
  const { name, main, version, private: local } = require(folder + '/package.json')
  const loaded = require(folder)
  assert.equal(loaded, require(folder))
  assert.equal(loaded, require(path.resolve(folder, main)))
  records[entry.name] = { name, main, version, local, ...describe(loaded) }
}
const arborist = require(path.resolve('workspaces', 'arborist'))
assert.equal(arborist.Arborist, arborist)
process.stdout.write(JSON.stringify(records))
