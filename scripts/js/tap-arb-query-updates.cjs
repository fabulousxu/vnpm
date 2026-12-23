'use strict'

const t = require('tap')
const updates = require('../vnpm-adapter/workspaces/arb-query-updates.cjs')
const query = require('../vnpm-adapter/workspaces/arb-query-plan.cjs')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')

t.test('query-selector-all outdated modes, multiple users and version arrays', async t => {
  const root = new Node({ path: '/p', pkg: { name: 'r', dependencies: { x: '^1.0.0' } } })
  const x = new Node({ parent: root, name: 'x', pkg: { name: 'x', version: '1.0.0' } })
  new Node({ parent: root, name: 'p', pkg: { name: 'p', private: true, version: '0.0.0' } })
  const y = new Node({ parent: x, name: 'x', pkg: { name: 'x', version: '3.0.0' } })
  let calls = 0
  const select = query(updates(async (name, options) => {
    t.equal(name, 'x')
    t.equal(options.fullMetadata, false)
    calls++
    return { versions: { '2.0.0': {}, '1.0.0': {}, '1.3.0': {} } }
  }))
  const ids = async text => (await select(root, text, { fullMetadata: true })).map(node => node.location)
  t.strictSame(await ids(':outdated(in-range), :outdated(out-of-range)'), [x.location])
  t.equal(calls, 1)
  t.equal(x.queryContext.versions, y.queryContext.versions)
  t.strictSame(x.queryContext.versions, ['1.0.0', '1.3.0', '2.0.0'])
  t.strictSame(x.queryContext.outdated, {
    inRange: [{ from: '', versions: ['1.3.0'] }],
    outOfRange: [{ from: '', versions: ['2.0.0'] }],
  })
  for (const value of [':outdated', ':outdated(minor)', ':outdated(major)']) {
    t.strictSame(await ids(value), [x.location], value)
  }
  for (const value of [':outdated(patch)', ':outdated(no-such-kind)']) {
    t.strictSame(await ids(value), [], value)
  }
  t.equal(calls, 6)
})

t.test('publication cutoff, absent or invalid ranges, rejection and skipped publication', async t => {
  const n = { name: 'a', location: '', package: {}, version: '1.0.0', queryContext: {}, edgesIn: new Set() }
  n.inventory = new Set([n])
  n.root = n
  const before = new Date('2020-01-01')
  const read = async () => ({ versions: { '1.0.1': {}, '3.0.0': {}, '2.0.0': {} },
    time: { '1.0.1': '2020-01-01', '2.0.0': '2021-01-01' } })
  const select = query(updates(read))
  t.equal((await select(n, ':outdated(in-range)', { before })).length, 0)
  t.strictSame(n.queryContext.versions, ['1.0.1'])
  n.edgesIn.add({ from: { location: 'here' }, spec: null })
  t.equal((await select(n, ':outdated(in-range)', { before })).length, 0)
  t.equal((await select(n, ':outdated(out-of-range)', { before, minReleaseAgeExclude: ['a'] })).length, 1)
  t.strictSame(n.queryContext.outdated.outOfRange,
    [{ from: 'here', versions: ['1.0.1', '2.0.0', '3.0.0'] }])
  const failed = query(updates(async () => { throw new Error('unavailable') }))
  t.strictSame(await failed(n, ':outdated'), [])
  t.strictSame(n.queryContext.versions, [])
  n.version = 5
  await t.rejects(select(n, ':outdated'), { name: 'TypeError', message: /Must be a string/ })
  const bad = query(updates(async () => ({ versions: { invalid: {} } })))
  await t.rejects(bad(n, ':outdated'), { name: 'TypeError', message: 'Invalid Version: invalid' })
  t.strictSame(n.queryContext.versions, ['invalid'])
})
