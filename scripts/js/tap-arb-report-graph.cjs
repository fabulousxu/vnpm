'use strict'

const t = require('tap')
const AuditReport = require('../vnpm-adapter/workspaces/arborist/lib/audit-report.js')
const populate = require('../vnpm-adapter/workspaces/arb-report-graph.cjs')

const setup = spec => {
  const root = { isTop: true, isProjectRoot: true }
  const parent = { version: '1.0.0', packageName: 'p', edgesIn: new Set([{ from: root, spec }]) }
  const child = { version: '1.0.0', packageName: 'c', edgesIn: new Set([{ from: parent, spec: '^1' }]) }
  const dropped = { ...child, isLink: true }
  const nodes = [parent, child, dropped]
  const queries = []
  const report = new AuditReport({ inventory: {
    query (key, name) {
      queries.push(name)
      return nodes.filter(n => n[key] === name)
    },
  } })
  const reason = (name, range, indirect) => ({
    name, range, severity: 'low', type: indirect ? 'metavuln' : 'advisory',
    dependency: indirect ? 'c' : name, versions: ['1.0.0', '1.0.1'],
    testVersion: v => v === range,
  })
  const first = reason('c', '1.0.0', false)
  const extra = reason('c', '1.0.0', false)
  const meta = reason('p', '1.0.0', true)
  report.report = { c: [first, first, extra, reason('c', '2.0.0', false)], gone: [reason('gone', '*', false)] }
  report.calculator = { calculate: async (name, entry) => name === 'p' ? meta : entry }
  return { report, queries, first, extra, child, root, parent }
}

t.test('deduplicate by identity, scan per range, reconcile after trimming', async t => {
  for (const spec of ['^1', 'file:../local']) {
    const { report, queries, first, extra, child, root, parent } = setup(spec)
    await populate(report)
    t.strictSame(queries, ['c', 'c', 'gone', 'p'])
    t.strictSame([...report.keys()], ['c', 'p'])
    const c = report.get('c')
    const p = report.get('p')
    t.equal(c.nodes.size, 1)
    t.ok(c.nodes.has(child))
    t.ok(p.nodes.has(parent))
    t.equal(c.advisories.size, 2)
    t.ok(c.advisories.has(first) && c.advisories.has(extra))
    t.ok(c.effects.has(p))
    t.ok(p.via.has(c))
    t.equal(c.fixAvailable, spec === '^1')
    t.equal(p.topNodes.has(root), spec !== '^1')
    t.equal(report.topVulns.get('p'), spec === '^1' ? undefined : p)
  }
})

t.test('initial and deferred rejection retain the exact failure and partial map', async t => {
  for (const fail of ['gone', 'p']) {
    const { report } = setup('*')
    const error = new Error('calculation failure')
    const prior = report.calculator.calculate
    report.calculator.calculate = async (name, entry) => {
      if (name === fail) {
        throw error
      }
      return prior(name, entry)
    }
    await populate(report).then(() => t.fail('expected rejection'), reason => t.equal(reason, error))
    t.equal(report.size, fail === 'p' ? 1 : 0)
  }
})

t.test('an unaffected parent does not enter the pending work set', async t => {
  const { report, queries, parent, child } = setup('^1')
  parent.version = '2.0.0'
  await populate(report)
  t.strictSame(queries, ['c', 'c', 'gone'])
  t.strictSame([...report.keys()], ['c'])
  t.ok(report.get('c').nodes.has(child))
  t.equal(report.get('c').effects.size, 0)
  t.equal(report.topVulns.size, 0)
})
