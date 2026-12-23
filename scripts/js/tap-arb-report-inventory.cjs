'use strict'

const t = require('tap')
const Report = require('../vnpm-adapter/workspaces/arborist/lib/audit-report.js')
const { skip } = require('../vnpm-adapter/workspaces/arb-report-inventory.cjs')

t.test('overlapping flags, duplicate versions, live workspace and omission checks', t => {
  const a = { packageName: 'a', version: '1', shouldOmit: () => false }
  const b = { ...a, version: '2', optional: true, dev: true }
  const obj = {}
  const c = { ...a, version: obj, packageName: 'c', peerOptional: true }
  const d = { ...a, packageName: 'd', isLink: true }
  const e = { ...a, packageName: 'e', shouldOmit: omit => omit.has('dev') }
  const f = { ...a, packageName: 'f', linksIn: new Set([b]) }
  const rows = [a, a, b, c, d, e, f]
  const inventory = {
    size: rows.length, values: () => rows,
    query: (key, name) => name ? rows.filter(n => n[key] === name) : new Set(rows.map(n => n[key])),
  }
  const tree = { inventory }
  const report = new Report(tree)
  t.equal(skip(report), false)
  t.equal(skip(new Report(tree, { audit: false })), true)
  t.equal(skip(new Report(tree, { offline: true })), true)
  t.equal(skip(new Report({ inventory: { size: 1 } })), true)
  t.equal(report.auditReportVersion, 2)
  t.throws(() => report.set('a', {}), /do not call AuditReport.set/)
  t.equal(report.isVulnerable(a), false)
  t.equal(report.shouldAudit({}), false)
  t.equal(report.shouldAudit({ ...a, isRoot: true }), false)
  t.equal(report.shouldAudit(f), false)
  t.same(report.prepareBulkData(), { a: ['1', '2'], c: [obj], e: ['1'] })
  t.equal(report.prepareBulkData().c[0], obj)
  const selected = new Set()
  const scoped = new Report(tree, { omit: ['dev'], filterSet: selected })
  t.equal(scoped.shouldAudit(e), false)
  t.equal(scoped.shouldAudit(a), true)
  selected.add(b)
  t.same(scoped.prepareBulkData(), { a: ['2'] })
  for (const name of ['c', 'a']) {
    Map.prototype.set.call(report, name, {
      toJSON: () => ({ name }), severity: 'low', isVulnerable: node => node === a,
    })
  }
  t.equal(report.isVulnerable(a), true)
  t.equal(report.isVulnerable(c), false)
  const output = report.toJSON()
  t.same(output.metadata.dependencies, { prod: 5, dev: 1, optional: 1, peer: 0, peerOptional: 1, total: 6 })
  t.same(output.metadata.vulnerabilities, { info: 0, low: 2, moderate: 0, high: 0, critical: 0, total: 2 })
  t.same(Object.keys(output.vulnerabilities), ['a', 'c'])
  output.metadata.vulnerabilities.low = 100
  t.equal(report.toJSON().metadata.vulnerabilities.low, 2)
  t.end()
})
