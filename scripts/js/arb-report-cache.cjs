'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { reportFiles, snapshot } = require('./arb-package-files.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const current = require('../../workspaces/arb-report-cache.cjs')
const cached = old('cacache')
const original = {
  key: (name, id) => 'security-advisory:' + name + ':' + id,
  get: (cache, { name, id }) => cached.get(cache, original.key(name, id)).then(
    ({ data }) => data.toString('utf8'), error => {
      if (error.code !== 'ENOENT') {
        throw error
      }
      return null
    }),
  put: async (cache, { name, id }, data) => {
    await cached.put(cache, original.key(name, id), data)
    return null
  },
}

const writes = (name, id, body, mode, index) => async (api, trace) => {
  const cache = resolve('cache-' + index)
  const start = Date.now()
  const key = api.key(name, id)
  const entry = { name, id }
  const text = JSON.stringify({ name, id, title: body, versions: ['1.0.0', '1.1.0'] })
  try {
    trace.push([key, await api.get(cache, entry), fs.existsSync(cache)])
    assert.equal(await api.put(cache, entry, text), null)
    const raw = await api.get(cache, entry)
    assert.equal(raw, text)
    const other = api === original ? current : original
    assert.equal(await other.get(cache, entry), text)
    trace.push([raw, await api.get(cache, { name, id: id + '-other' })])
    const info = await cached.get.info(cache, key)
    assert.equal(info.size, text.length)
    trace.push([info.key, info.integrity, info.size])
    if (mode > 0) {
      const next = mode === 1 ? text : JSON.stringify({ name, id, title: body, next: true })
      await api.put(cache, entry, next)
      assert.equal(await api.get(cache, entry), next)
      assert.equal(await other.get(cache, entry), next)
    }
    return reportFiles(cache, api === original, index, start, key)
  } finally {
    fs.rmSync(cache, { force: true, recursive: true })
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (const name of ['demo', '@local/pkg']) {
    for (const id of ['abc/+==', '0']) {
      for (const body of ['plain', '重庆', 'a🍎b', 'line\n"quote"']) {
        for (const mode of [0, 1, 2]) {
          const { state } = await compare(writes(name, id, body, mode, index++))
          assert(!state.error)
        }
      }
    }
  }
  const root = resolve('protected')
  const path = resolve(root, 'cache')
  const valid = JSON.stringify({ name: 'a', id: 'b' })
  fs.mkdirSync(root)
  for (const input of [null, [], ['/', 'a', 'b', valid], ['relative', 'a', 'b', valid],
    [path, '', 'b', valid], [path, 'a', '', valid], [path, 'a', 'b', []],
    [path, 'a', 'b', '{'], [path, 'a', 'b', '{}'], [path, 'a', 'c', valid]]) {
    const { state } = await protect(() => call('arb.reportFile', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
    assert.deepEqual(fs.readdirSync(root), [])
  }
  const foreign = resolve(root, 'other')
  fs.mkdirSync(foreign)
  fs.symlinkSync(foreign, path)
  const before = snapshot(root)
  for (const input of [null, valid]) {
    const { state } = await protect(() => call('arb.reportFile', [path, 'a', 'b', input]))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFECACHE')
    assert.deepEqual(snapshot(root), before)
  }
}

run('arb-report-cache', 'audit-report', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
