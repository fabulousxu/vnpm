'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arb-report-range.cjs')
const original = old('@npmcli/metavuln-calculator/lib/advisory.js')
const versions = ['2.0.0', '1.0.0', '1.1.0', '1.1.1', '1.1.1-beta.0', '1.2.0', '1.1.2', '2.0.1']
const ranges = ['*', '<1.1.1', '1.x', '>=1.1 <2', '1.0.0 || 1.1.1', '1.1.1-beta.0', '>=3', '<0.0.0-0']
const specs = ['*', '^1', '1.0.0', 'file:../a', '2.x', '^3', undefined]
const row = (name, values, body = () => ({})) => ({ name, versions: Object.fromEntries(
  values.map((version, index) => [version, { name, version, ...body(index) }])) })
const source = range => ({ id: 25, title: 'summary', url: 'https://example.invalid/25', cwe: [],
  cvss: { score: 4 }, vulnerable_versions: range })
const snapshot = entry => [entry.type, entry.updated, entry.range, JSON.stringify(entry), Object.keys(entry)]
const save = entry => JSON.parse(JSON.stringify(entry))

const trial = (range, mask, offset) => (Api, trace) => {
  const input = source(range)
  const data = mask & 1 ? versions.slice(0, 5) : versions.slice()
  if (mask & 2) {
    data.reverse()
  }
  const a = new Api('a', input)
  assert.equal(input.name, 'a')
  assert.equal(a.cwe, input.cwe)
  assert.equal(a.cvss, input.cvss)
  trace.push(snapshot(a))
  const info = row('a', data)
  assert.equal(a.load({}, info), a)
  assert.equal(a.packument, info)
  trace.push(snapshot(a))
  const cache = save(a)
  const b = new Api('b', a)
  const body = index => {
    const key = ['dependencies', 'optionalDependencies', 'peerDependencies', 'devDependencies'][mask >> 2 & 3]
    return { [key]: { a: specs[(index + offset) % specs.length] },
      bundleDependencies: mask & 16 ? ['a'] : ['else'] }
  }
  b.load({}, row('b', versions, body))
  trace.push(snapshot(b), snapshot(a))
  for (const v of [...data, '4.0.0', '1.0.0-abc', '9.0.0']) {
    const spec = specs[(offset + v.length) % specs.length]
    const result = b.testVersion(v, spec)
    assert.equal(b.testVersion(v, '1.x'), result)
    trace.push([v, spec, a.testVersion(v), result])
  }
  for (const spec of specs.slice(0, -1)) {
    const result = b.testSpec(spec)
    assert.equal(b.testSpec(spec), result)
    trace.push([spec, a.testSpec(spec), result])
  }
  trace.push(snapshot(b), snapshot(a))
  const next = new Api('a', source(range))
  next.load(cache, row('a', mask & 32 ? versions.slice(1) : data))
  trace.push(snapshot(next))
  return [snapshot(next), cache]
}

const invalid = i => (Api, trace) => {
  const a = new Api('a', { id: 0 })
  const doc = row('a', ['1.0.0'])
  trace.push(snapshot(a))
  try {
    switch (i) {
      case 0: return a.load(null, doc)
      case 1: return a.load(123, doc)
      case 2: return a.load({}, null)
      case 3: return a.load({}, 'pack')
      case 4: return a.load({ id: 'wrong' }, doc)
      case 5: return a.load({}, {})
      case 6: return a.load({}, { name: 'b' })
      case 7: return a.load({}, doc).load({}, doc)
      case 8: return a.load({}, row('a', ['wrong']))
      case 9: return a.load({}, row('a', ['1.0.0', 'wrong']))
    }
  } finally {
    trace.push([a.packument, a.updated, a.versions, a.range])
  }
}

const tests = async (compare, protect) => {
  for (const range of ranges) {
    for (let mask = 0; mask < 64; ++mask) {
      const { state } = await compare(trial(range, mask, (mask + range.length) % specs.length))
      assert(!state.error)
    }
  }
  for (let i = 0; i < 10; i++) {
    const { state } = await compare(invalid(i))
    assert(state.error)
  }
  for (const body of [true, {}, [], 0, ['matches', true, '1.0.0'], ['test', false, '*', '1.0.0', {}, null],
    ['test', null, '*', '1.0.0', {}, 5], ['load', 'a', 'id', {}, {}, {}, ['a', '*', [1], true]]]) {
    const { state } = await protect(() => call('arb.reportRange', body))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-report-range', 'audit-report', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
