'use strict'

const t = require('tap')
const notices = require('../vnpm-adapter/workspaces/arb-query-notices.cjs')
const query = require('../vnpm-adapter/workspaces/arb-query-plan.cjs')

t.test('group versions once, retain matching records and inherit cached results in nested queries', async t => {
  const root = { name: 'root', location: '', isProjectRoot: true }
  const item = (name, location, version, hidden) =>
    ({ name, location, version, package: { private: hidden }, queryContext: { old: 1 } })
  const x = item('example', 'a', '1.0.0')
  const y = item('example', 'b', '2.0.0')
  const z = item('example', 'c', '1.0.0')
  const skip = item('hidden', 'd', '1.0.0', true)
  root.root = root
  root.inventory = new Set([root, x, y, skip, z])
  const note = { id: 'synthetic', severity: 'moderate', cwe: ['CWE-1', 'CWE-2'], vulnerable_versions: '1' }
  const calls = []
  const select = query(notices(async (path, opts) => {
    calls.push([path, opts])
    return { json: async () => ({ example: [note] }) }
  }))
  const ids = async (q, options) => (await select(root, q, options)).map(n => n.location)
  t.strictSame(await ids(':not(*):vuln'), [])
  t.equal(calls.length, 0)
  t.strictSame(await ids(':vuln:not(:vuln([severity=low]))', {
    registry: 'first', auditRegistry: 'other', method: 'GET',
  }), ['a', 'c'])
  t.strictSame(calls, [['/-/npm/v1/security/advisories/bulk', {
    registry: 'other', auditRegistry: 'other', method: 'POST', gzip: true,
    body: { example: ['1.0.0', '2.0.0'] },
  }]])
  t.strictSame(await ids(':root:not(:root):vuln'), [])
  t.equal(calls.length, 2)
  t.strictSame(calls[1], ['/-/npm/v1/security/advisories/bulk', {
    registry: undefined, method: 'POST', gzip: true, body: {},
  }])
  t.strictSame(x.queryContext, { advisories: [note] })
  t.equal(z.queryContext.advisories[0], note)
  t.strictSame(y.queryContext, { old: 1 })
  t.strictSame(skip.queryContext, { old: 1 })
  for (const q of [':vuln([cwe])', ':vuln([severity=moderate][cwe=1][cwe=2])',
    ':vuln([cwe=3],[cwe=2])', ':vuln([severity])']) {
    t.strictSame(await ids(q), ['a', 'c'], q)
  }
  t.strictSame(await ids(':vuln([cwe=1][cwe=3])'), [])
  t.strictSame(await ids(':vuln([severity=low])'), [])
  note.cwe = []
  t.strictSame(await ids(':vuln([cwe])'), [])
  note.vulnerable_versions = null
  await t.rejects(ids(':vuln'), { name: 'TypeError', message: /null/ })
  note.vulnerable_versions = 'bad'
  await t.rejects(ids(':vuln'), { name: 'TypeError', message: 'Invalid comparator: bad' })
  const failed = query(notices(async () => { throw new Error('synthetic') }))
  await t.rejects(failed(root, ':vuln'), { message: 'synthetic' })
})
