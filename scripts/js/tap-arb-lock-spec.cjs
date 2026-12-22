'use strict'

const t = require('tap')
const fromLock = require('../vnpm-adapter/workspaces/arborist/lib/spec-from-lock.js')
const inject = require('./fixtures/vnpm-inject.cjs')

t.test('resolution checks read live data in order', async t => {
  const reads = []
  const lock = new Proxy({ version: '1.0.0', from: '^1', resolved: 'file:p.tgz' }, {
    get (data, key) { reads.push(key); return data[key] },
  })
  t.equal(fromLock('p', lock).rawSpec, '1.0.0')
  t.strictSame(reads, ['version', 'version', 'integrity', 'from', 'from', 'version', 'version'])
  reads.length = 0
  lock.integrity = 'test'
  t.equal(fromLock('p', lock).rawSpec, '1.0.0')
  t.strictSame(reads, ['version', 'version', 'integrity'])
  lock.integrity = ''
  lock.from = 'file:a.tgz'
  t.equal(fromLock('p', lock).rawSpec, 'file:p.tgz')
  lock.from = 'bad value'
  t.equal(fromLock('p', lock).rawSpec, '1.0.0')
  t.equal(fromLock('p', {}).raw, 'p@undefined')
  t.strictSame(fromLock('p', null), {})
  t.strictSame(fromLock('p', { version: {} }), {})
  t.equal(fromLock('p', { from: '^1', resolved: './a' }).rawSpec, './a')
  t.equal(fromLock('p', { version: 'github:user/project', resolved: '1.2.3' }).type, 'git')
})

t.test('malformed lock fallback must not hide a failed channel', async t => {
  const failure = Object.assign(new Error('interrupted'), { code: 'EAPIPROCESS' })
  const read = inject('arborist/lib/spec-from-lock.js', {
    'arb-spec.cjs': { resolve: () => { throw failure } },
  })
  t.throws(() => read('a', { version: '1' }), { code: 'EAPIPROCESS' })
  t.throws(() => read('a', {}), { code: 'EAPIPROCESS' })
})
