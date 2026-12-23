'use strict'

const t = require('tap')
const { initialize, decide } = require('../vnpm-adapter/workspaces/arb-diff-action.cjs')

t.test('diff.js root, version, patch, bin and metadata decisions', t => {
  const node = { isRoot: false, binPaths: [__filename], version: '1.2.3' }
  const base = { ...node, integrity: 'sha512-abcd' }
  const root = { isRoot: true }
  t.equal(decide(node, null), 'REMOVE')
  t.equal(decide(null, node), 'ADD')
  t.equal(decide(null, { inDepBundle: true }), null)
  t.equal(decide(root, root), null)
  t.equal(decide(root, node), 'CHANGE')
  t.equal(decide(node, root), 'CHANGE')
  t.equal(decide(node, { ...node, patched: { integrity: 'test' } }), 'CHANGE')
  t.equal(decide({ ...node, patched: { integrity: 'test' } }, node), 'CHANGE')
  t.equal(decide(node, { ...node, patchRemoved: true }), 'CHANGE')
  t.equal(decide(node, node), null)
  const uri = { ...node, resolved: 'local' }
  t.equal(decide(uri, uri), null)
  t.equal(decide(uri, node), 'CHANGE')
  t.equal(decide(node, uri), 'CHANGE')
  t.equal(decide(base, node), 'CHANGE')
  t.equal(decide(node, base), 'CHANGE')
  t.equal(decide(base, base), null)
  t.equal(decide(base, { ...base, binPaths: [__filename + '.absent'] }), 'CHANGE')
  t.equal(decide(base, { ...base, integrity: 'sha512-efgh' }), 'CHANGE')
  t.throws(() => decide(base, { ...base, integrity: 'invalid' }), TypeError)
  const diff = {}
  initialize(diff, { actual: node })
  t.equal(diff.action, 'REMOVE')
  t.notOk(Object.hasOwn(diff, 'integrity'))
  initialize(diff, { actual: node, ideal: base })
  t.equal(diff.integrity, base.integrity)
  t.equal(diff.ideal, base)
  t.strictSame(diff.children, [])
  t.end()
})
