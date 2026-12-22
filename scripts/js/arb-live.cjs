'use strict'

const assert = require('node:assert/strict')
const { openSync, closeSync, writeSync } = require('node:fs')
const { networkInterfaces } = require('node:os')
const { resolve } = require('node:path')
const { createRequire } = require('node:module')
const { shape } = require('./api-live.cjs')

const old = createRequire(resolve(process.argv[2], 'package.json'))

// Several Arborist classes are self-referential and expose circular
// mutable graphs. Each case explicitly observes references and aliases
// before crossing the JSON trace boundary.
const run = async (file, name, native, tests) => {
  assert.deepEqual(Object.keys(networkInterfaces()), ['lo'])
  const original = old('@npmcli/arborist/lib/' + name + '.js')
  const counts = { direct: 0, protection: 0 }
  const fd = openSync(file + '.jsonl', 'wx', 0o600)
  const observe = async (impl, fn) => {
    const logs = []
    const effects = []
    const log = (...args) => logs.push(args)
    let state
    process.on('log', log)
    try {
      let result = fn(impl, effects)
      const promise = result instanceof Promise
      if (promise) {
        result = await result
      }
      state = { promise, value: shape(result) }
    } catch (e) {
      if (e instanceof assert.AssertionError) {
        throw e
      }
      state = { error: { name: e.name, message: e.message, properties: shape(e) } }
    } finally {
      process.off('log', log)
    }
    writeSync(fd, JSON.stringify({ original: impl === original, state, effects, logs }) + '\n')
    return { state, effects, logs }
  }
  const compare = async fn => {
    const js = await observe(original, fn)
    const candidate = await observe(native, fn)
    assert.deepStrictEqual(candidate, js, 'Arborist comparison ' + counts.direct)
    counts.direct++
    return js
  }
  const protect = async fn => {
    const result = await observe(native, fn)
    counts.protection++
    return result
  }
  const contrast = async fn => {
    const js = await observe(original, fn)
    const candidate = await observe(native, fn)
    counts.contrasts = (counts.contrasts || 0) + 1
    return { js, candidate }
  }
  try {
    await tests(compare, protect, contrast, original)
    process.stdout.write(JSON.stringify(counts))
  } finally {
    closeSync(fd)
  }
}

module.exports = { old, run }
