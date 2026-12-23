'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arb-report-calculator.cjs')
let io
const reference = () => {
  const id = old.resolve('@npmcli/metavuln-calculator')
  const load = createRequire(id)
  const modules = new Map()
  for (const name of ['pacote', 'cacache']) {
    const path = load.resolve(name)
    load(path)
    modules.set(path, load.cache[path].exports)
  }
  const saved = load.cache[id]
  try {
    load.cache[load.resolve('pacote')].exports = { packument: (...args) => io.fetch(...args) }
    load.cache[load.resolve('cacache')].exports = {
      get: (...args) => io.get(...args), put: (...args) => io.put(...args),
    }
    delete load.cache[id]
    return load(id)
  } finally {
    for (const [path, value] of modules) {
      load.cache[path].exports = value
    }
    if (saved) {
      load.cache[id] = saved
    } else {
      delete load.cache[id]
    }
  }
}
const original = reference()
const key = arg => typeof arg === 'string' ? arg : 'security-advisory:' + arg.name + ':' + arg.id
const source = id => ({ id, severity: 'low', title: 'local', vulnerable_versions: '1.x' })

const trial = (mask, kind, fault) => async (Api, trace) => {
  const name = mask & 1 ? 'foo' : '@scope/foo'
  const data = new Map()
  const options = { ...(mask & 2 && { cache: '/example' }), nested: { test: mask } }
  const make = () => Api === original ? new Api(options) : new Api(options, io)
  const observe = opts => {
    assert.notEqual(opts, options)
    assert.equal(opts.nested, options.nested)
    trace.push(['options', Object.keys(opts), opts.cache])
  }
  const record = { name, versions: { '2.0.0': {}, '1.0.1': {}, '1.0.0': {} } }
  const counts = { fetch: 0, get: 0, put: 0 }
  io = {
    async fetch (pkg, opts) {
      trace.push(['fetch', pkg])
      counts.fetch++
      observe(opts)
      if (mask & 4) {
        await Promise.resolve()
        await Promise.resolve()
      }
      if (mask & 8) {
        throw new Error('document unavailable')
      }
      return fault === 'wrong' ? { ...record, name: 'other' } : record
    },
    async get (path, row, opts) {
      trace.push(['get', path, key(row)])
      counts.get++
      observe(opts)
      if (mask & 16) {
        await Promise.resolve()
      }
      if (mask & 32) {
        throw new Error('missing record')
      }
      const raw = fault === 'syntax' ? '{broken' : fault === 'id' ? '{"id":"wrong"}' : data.get(key(row)) || '{}'
      return Api === original ? { data: raw } : raw
    },
    async put (path, row, raw, opts) {
      trace.push(['put', path, key(row), raw])
      counts.put++
      observe(opts)
      if (mask & 64) {
        throw new Error('cache unavailable')
      }
      data.set(key(row), raw)
    },
  }
  const timer = (...args) => trace.push(args)
  const instance = make()
  assert.notEqual(instance.options, instance.options)
  assert.equal(instance.options.cache, instance.cache)
  trace.push([instance.cache, instance.options, Object.getOwnPropertySymbols(instance).map(String)])
  const ids = [[1, 1, 1], [1, 2, 1], [1, '1', 3], [undefined, null, undefined]][kind]
  const inputs = ids.map(source)
  process.on('time', timer)
  try {
    const tasks = inputs.map(entry => instance.calculate(name, entry))
    const outcomes = await Promise.allSettled(tasks)
    for (const row of outcomes) {
      if (fault) {
        assert.equal(row.status, 'rejected')
      } else {
        assert.equal(row.status, 'fulfilled')
        if (!(mask & 8)) {
          assert.equal(row.value.packument, record)
        }
      }
    }
    assert.equal(counts.fetch, 1)
    assert.equal(counts.get, kind === 1 || kind === 2 ? 2 : 1)
    const first = outcomes[0]
    const again = await Promise.allSettled([instance.calculate(name, source(ids[0]))])
    assert.equal(again[0].value, first.value)
    assert.equal(again[0].reason, first.reason)
    trace.push([inputs, outcomes.map(({ value }) => value && [value === first.value, value.updated, JSON.stringify(value)])])
    if (fault) {
      throw first.reason
    }
    const warm = await make().calculate(name, source(ids[0]))
    assert.equal(warm.updated, !!(mask & (32 | 64)))
    trace.push(['warm', warm.updated, JSON.stringify(warm)])
    return [counts, [...data]]
  } finally {
    process.off('time', timer)
    trace.push(['io', { ...counts }])
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 128; ++mask) {
    for (let kind = 0; kind < 4; ++kind) {
      const { state } = await compare(trial(mask, kind))
      assert(!state.error)
    }
  }
  for (const kind of ['wrong', 'syntax', 'id']) {
    for (const mask of [0, 3, 4, 16]) {
      const { state } = await compare(trial(mask, 0, kind))
      assert(state.error)
    }
  }
  for (const data of [false, [], 123, {}, ['start', 1], ['finish', {}], ['times', 'a', 'id']]) {
    const { state } = await protect(() => call('arb.reportCalculator', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-report-calculator', 'audit-report', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
