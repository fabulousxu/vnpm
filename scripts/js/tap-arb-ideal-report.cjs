'use strict'

const t = require('tap')
const { active, avoid, queue } = require('../vnpm-adapter/workspaces/arb-ideal-report.cjs')
const resolved = Symbol.for('resolvedAdd')

t.test('requeue dependents and refresh only changed owners once', async t => {
  const logs = []
  const listener = (...args) => logs.push(args)
  const from = { name: 'b', location: 'b' }
  const bundled = { location: 'c', name: 'c', version: '1', getBundler: () => from }
  const node = { getBundler: () => null, edgesIn: [{ from }] }
  const blocked = { version: '2', before: '2020-01-12' }
  const entry = { name: 'a', nodes: [node, bundled], fixBlockedByReleaseAge: blocked, range: '1' }
  const arb = { [resolved]: [], options: {}, addTracker (...args) { logs.push(args) } }
  const depsQueue = []
  t.equal(active(arb), false)
  t.equal(avoid(arb, 'a'), null)
  arb.auditReport = new Map([['a', entry]])
  t.equal(active(arb), true)
  t.equal(avoid(arb, 'b'), null)
  t.equal(avoid(arb, 'a'), '1')
  process.on('log', listener)
  try {
    await queue(arb, { depsQueue }, {})
    t.equal(depsQueue[0], from)
    t.match(logs[0], ['warn', 'audit', /2020-01-12/])
    t.strictSame(logs[1], ['idealTree', 'b', 'b'])
    t.match(logs[2], ['warn', 'audit fix c@1', /bundled dependency/])
    const calls = []
    const pkg = {}
    const owner = {
      target: { path: process.cwd() }, isProjectRoot: true,
      get package () { return pkg }, set package (obj) { calls.push(obj) },
    }
    const topNodes = [owner, { location: 'nested' }]
    const fixAvailable = { name: 'a', version: '2.0.0', isSemVerMajor: true }
    arb.auditReport.topVulns = new Map([
      ['a', { topNodes, fixAvailable, simpleRange: '<2' }],
      ['b', { topNodes, simpleRange: '*' }],
      ['c', { topNodes, fixAvailable: { name: 'c', version: '2.1.0' } }],
    ])
    arb.options.force = true
    const options = { rm: ['keep'] }
    await queue(arb, { depsQueue }, options)
    t.strictSame(options, { add: [], rm: ['keep'] })
    t.strictSame(calls, [{ dependencies: { a: '2.0.0', c: '2.1.0' } }])
    t.equal(calls[0], pkg)
    t.strictSame(arb[resolved].map(s => s.name), ['a', 'c'])
    t.match(logs.at(-4), ['warn', 'audit', /No fix available/])
    t.match(logs.at(-1), ['warn', 'audit', /Manual fix required/])
    entry.fixBlockedByReleaseAge = null
    options.add.push('other')
    options.rm = null
    await queue(arb, { depsQueue }, options)
    t.strictSame(options, { add: ['other'], rm: [] })
  } finally {
    process.off('log', listener)
  }
})
