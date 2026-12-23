'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist/lib/vuln.js')
const versions = ['2.0.0', '1.0.0', '3.1.0', '1.2.3', '2.0.0-next.0', '1.0.0+a', '1.0.0+b']
const ranges = ['*', '^1.2.0', '>=1.0.0 <3.0.0', '<1.2 || 3.x', '~2.0.0', '2.0.0-next.0',
  '1.0.0 - 2.0.0', '2.*', '1.2.3', '>10', '', '<=v2.0.0']
const specs = ['*', '^1', '2.x', '>=1.0.0 <3.0.0', '1.2.3', '2.0.0-next.0',
  'npm:target@^1', 'npm:@s/pkg@3', 'file:./local', 'latest', '>=3', '~2.0.0']
const levels = ['info', 'low', 'moderate', 'high', 'critical']

const item = (Api, name, range, severity, releases) => {
  const advisory = { name, range, severity, versions: releases, source: 13, id: 'a', packument: { name },
    testVersion: version => version === '1.0.0' }
  const entry = new Api({ name, advisory })
  assert.equal(entry.versions, releases)
  assert.equal(entry.packument, advisory.packument)
  return entry
}

const rangeTest = (range, spec, list) => (Api, trace) => {
  const copy = list.slice()
  const entry = item(Api, 'example', range, 'moderate', copy)
  const before = entry.testSpec(spec)
  trace.push([before, entry.range, [...copy]])
  const simple = entry.simpleRange
  assert.equal(entry.simpleRange, simple)
  assert.equal(entry.versions, copy)
  trace.push([simple, entry.range, [...copy], entry.testSpec(spec)])
  return JSON.stringify(entry)
}

const graph = (mask, severity, level) => (Api, trace) => {
  const make = (name, value) => item(Api, name, '^1.0.0', value, versions.slice())
  const a = make('a', severity)
  const b = make('b', level)
  const c = make('c', 'low')
  const data = [a, b, c]
  const fixes = [true, false, { version: '1', isSemVerMajor: false }, { version: '2', isSemVerMajor: true }]
  const meta = { type: 'metavuln', dependency: 'b', name: 'a', severity: level, range: '3.x',
    versions: a.versions, testVersion: version => { trace.push(['test', version]); return version === '3.1.0' } }
  const record = () => trace.push(data.map(x => [x.name, fixes.indexOf(x.fixAvailable), x.severity, x.range,
    [...x.effects].map(y => y.name), [...x.via].map(y => y.name)]))
  a.addAdvisory(meta)
  a.addAdvisory(meta)
  b.fixAvailable = fixes[(mask >> 2) % 4]
  a.addVia(b)
  b.addVia(c)
  if (mask & 16) {
    c.addVia(a)
  }
  a.fixAvailable = fixes[mask % 4]
  record()
  assert.equal(a.severity, levels[Math.max(levels.indexOf(severity), levels.indexOf(level))])
  assert(b.effects.has(a))
  a.fixBlockedByReleaseAge = mask & 32 ? { version: '3.1.0', before: '2020-01-01' } : false
  for (const version of ['1.0.0', '3.1.0', '', '2.0.0']) {
    const node = { package: { version }, location: 'node_modules/a-' + version,
      edgesIn: new Set([{ from: { isProjectRoot: !!(mask & 1), isWorkspace: !!(mask & 2) } }]) }
    const result = a.isVulnerable(node)
    assert.equal(result, version === '1.0.0' || version === '3.1.0')
    node.package.version = ''
    assert.equal(a.isVulnerable(node), result)
    trace.push([result, a.nodes.has(node), a.isDirect])
  }
  trace.push(JSON.stringify(a), JSON.stringify(c))
  a.deleteAdvisory(meta)
  assert.equal(a.severity, severity)
  assert(!a.via.has(b) && !b.effects.has(a))
  record()
  return JSON.stringify(data)
}

const tests = async (compare, protect) => {
  for (const range of ranges) {
    for (const spec of specs) {
      for (const list of [[], ['1.0.0'], versions, versions.slice().reverse()]) {
        const { state } = await compare(rangeTest(range, spec, list))
        assert(!state.error)
      }
    }
  }
  for (let mask = 0; mask < 64; ++mask) {
    for (const severity of levels) {
      for (const level of levels) {
        const { state } = await compare(graph(mask, severity, level))
        assert(!state.error)
      }
    }
  }
  for (const value of ['bad', '1.0.0.0', 'not-a-release']) {
    const { state } = await compare(Api => item(Api, 'demo', '*', 'low', ['1.0.0', value]).simpleRange)
    assert.equal(state.error.name, 'TypeError')
  }
  for (const list of [['invalid', 'broken'], ['3.4.5', 'a'.repeat(257)],
    ['2.0.0', '99999999999999999.0.0'], ['0.0.0', '1.9007199254740992.1']]) {
    const { state } = await compare(Api => item(Api, 'demo', '*', 'low', list.slice()).simpleRange)
    assert.equal(state.error.name, 'TypeError')
  }
  for (const list of [['1.0.0+z', '1.0.0+a', '1.0.0', '0.0.1'], ['=01.2.3', '01.02.03', '1.2.3'],
    ['broken'], ['1.0.0+z', '1.0.0+a', '1.0.0+a']]) {
    const { state } = await compare(rangeTest('>=1.0.0 <1.3.0', '^1', list))
    assert(!state.error)
  }
  for (const invalid of [true, false, {}, 0, [], ['spec'], ['test', '*', '*', [null]], ['simplify', [2], '']]) {
    const { state } = await protect(() => call('arb.reportItem', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-report-item', 'vuln', current, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
