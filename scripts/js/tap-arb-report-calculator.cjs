'use strict'

const t = require('tap')
const Calculator = require('../vnpm-adapter/workspaces/arb-report-calculator.cjs')
const source = id => ({ id, title: 'local', vulnerable_versions: '^1' })
const doc = { name: 'demo', versions: { '1.0.0': {}, '2.0.0': {} } }

t.test('read the preloaded document and share a single pending result', async t => {
  const registry = 'https://example.invalid/'
  const cache = t.testdir()
  const packumentCache = new Map([['full:' + registry + 'demo', doc]])
  const opts = { cache, registry, offline: true, fullMetadata: true, packumentCache }
  const calc = new Calculator(opts)
  const [a, b, c] = await Promise.all([1, 1, 2].map(id => calc.calculate('demo', source(id))))
  t.equal(a, b)
  t.not(a, c)
  t.equal(a.packument, doc)
  t.equal(c.packument, doc)
  t.equal(calc.options.packumentCache, packumentCache)
  t.not(calc.options, calc.options)
  t.equal(await calc.calculate('demo', source(1)), a)
  t.ok(a.updated)
  const restored = await new Calculator(opts).calculate('demo', { ...source(1), title: 'changed' })
  t.equal(restored.title, a.title)
  t.notOk(restored.updated)
  t.strictSame(restored.versions, a.versions)
  t.match(new Calculator().cache, /\.npm\/_cacache$/)
})

t.test('distinct input keys use one disk record and one package lookup', async t => {
  const hits = { get: 0, put: 0, fetch: 0 }
  const fail = name => async () => {
    hits[name]++
    throw new Error('read or write unavailable')
  }
  const calc = new Calculator({}, { get: fail('get'), put: fail('put'), fetch: fail('fetch') })
  const [a, b] = await Promise.all([undefined, null].map(id => calc.calculate('demo', source(id))))
  t.not(a, b)
  t.equal(a.id, b.id)
  t.same(a.packument, { name: 'demo', versions: {} })
  t.strictSame(hits, { get: 1, put: 2, fetch: 1 })
})

t.test('malformed stored data retains the rejected task', async t => {
  let reads = 0
  const calc = new Calculator({}, { get: async () => { reads++; return '{' }, fetch: async () => doc })
  let first
  for (let i = 0; i < 2; i++) {
    await calc.calculate('demo', source(1)).then(() => t.fail('expected parse failure'), error => {
      t.equal(error.code, 'EJSONPARSE')
      first ??= error
      t.equal(error, first)
    })
  }
  t.equal(reads, 1)
})
