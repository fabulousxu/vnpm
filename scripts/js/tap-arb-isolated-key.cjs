'use strict'

const t = require('tap')
const { createHash } = require('node:crypto')
const key = require('../vnpm-adapter/workspaces/arb-isolated-key.cjs')
const { call } = require('../vnpm-adapter/workspaces/arb-client.cjs')
const expected = text => 'root@1-' + createHash('shake256', { outputLength: 16 })
  .update(text).digest('base64url')
const node = packageName => ({ packageName, version: '1', resolved: 'local' })

t.test('first paths in cycles and diamonds depend on traversal, not sort order', t => {
  const root = node('root')
  const a = node('a')
  const b = node('b')
  const child = node('child')
  root.dependencies = [b, a]
  a.dependencies = [child, root]
  b.dependencies = [b, child, child]
  const shared = ['root@1::local', 'root@1->b@1::local', 'root@1->a@1::local']
  const first = 'root@1->b@1->child@1::local'
  const next = 'root@1->a@1->child@1::local'
  t.equal(key(root), expected([...shared, first].sort().join(',')))
  root.dependencies.reverse()
  t.equal(key(root), expected([...shared, next].sort().join(',')))
  a.dependencies[0] = { ...child }
  t.equal(key(root), expected([...shared, first, next].sort().join(',')))
  t.end()
})

t.test('patch metadata participates in the input and root suffix', t => {
  const root = node('root')
  root.patched = { integrity: 'record' }
  t.equal(key(root), expected('root@1::local::patch:record') + '+patch')
  const child = node('child')
  child.patched = root.patched
  root.dependencies = [child]
  delete root.patched
  t.equal(key(root), expected('root@1->child@1::local::patch:record,root@1::local'))
  t.throws(() => call('arb.isolatedKey', ['text', [['root', '1', 'local', null, ['missing']]]]),
    { code: 'EAPIPROTOCOL' })
  t.throws(() => call('arb.isolatedKey', ['key', 'root', '1', true, 'AA==']), { code: 'EAPIPROTOCOL' })
  t.end()
})
