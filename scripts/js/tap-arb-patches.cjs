'use strict'

const t = require('tap')
const { createHash } = require('node:crypto')
const { symlinkSync } = require('node:fs')
const { join } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const impl = 'arborist/lib/patched-dependencies.js'
const { patchIntegrity } = require('../vnpm-adapter/workspaces/arb-hash.cjs')
const { parseSelector, matchSelector, resolvePatchedDependencies: apply } =
  require('../vnpm-adapter/workspaces/' + impl)

const tree = (patches, ...list) => ({ package: { patchedDependencies: patches }, inventory: new Set(list) })
const node = (name, fields) => ({ name, version: '1.2.3', edgesIn: [], ...fields })

t.test('selector object identity and shared file digest', async t => {
  t.throws(() => parseSelector(false), { name: 'TypeError' })
  const first = parseSelector('p@1.0.0')
  const second = parseSelector('p@^1')
  t.equal(matchSelector([first, second], node('p')), second)
  t.equal(matchSelector([second], node('p', { version: '2.1.2' })), null)
  t.throws(() => matchSelector([first], { name: 'p' }), { name: 'TypeError' })
  const broad = parseSelector('p@*')
  const narrow = parseSelector('p@~1.2')
  t.equal(matchSelector([narrow, broad], node('p')), narrow)
  t.equal(matchSelector([narrow, broad], node('q')), null)
  t.equal(matchSelector([narrow, second], node('p', { version: '3.2.1' })), null)
  const plain = parseSelector('p')
  t.equal(matchSelector([plain], node('p')), plain)
  const text = '--- a/f\n+++ b/f\n@@ -1 +1 @@\n-x\n+y\n'
  const path = t.testdir({ 'p.patch': text })
  const p = node('p', { edgesIn: [{ spec: '' }, { spec: 'npm:other@^1' }] })
  const q = node('q')
  const old = node('r', { patched: { path: 'r.patch' } })
  const untouched = node('p', { isProjectRoot: true })
  const skip = node('p', { isWorkspace: true })
  const patches = { p: 'p.patch', q: 'p.patch', ignored: 'absent' }
  const fixture = tree(patches, p, q, old, skip, untouched, node('unmatched'))
  await apply(fixture, { path, rm: ['ignored'] })
  const integrity = 'sha512-' + createHash('sha512').update(text).digest('base64')
  t.equal(patchIntegrity(text), integrity)
  t.same(p.patched, { path: 'p.patch', integrity })
  t.same(p.patched, q.patched)
  t.not(p.patched, q.patched)
  t.equal(old.patched, null)
  t.equal(old.patchRemoved, true)
  t.equal(skip.patched, undefined)
  t.equal(untouched.patched, undefined)
  t.same(fixture.package.patchedDependencies, { p: 'p.patch', q: 'p.patch' })
})

t.test('mutation order and rejected patch inputs', async t => {
  const path = t.testdir({ dir: {}, 'q.patch': 'ok' })
  symlinkSync('q.patch', join(path, 'link'))
  const x = node('x')
  const removed = tree({ x: 'unread' })
  await apply(removed, { rm: ['x', 2] })
  t.equal(removed.package.patchedDependencies, undefined)
  await apply({ inventory: [] }, {})
  await apply(tree({ x: 'missing' }), { allowUnusedPatches: true })
  await t.rejects(apply(tree({ x: 'missing' }), {}), { code: 'EPATCHUNUSED', unused: ['x'] })
  await t.rejects(apply(tree({}, node('m', {
    isWorkspace: true, package: { patchedDependencies: { x: 'q.patch' } },
  })), {}), { code: 'EPATCHWORKSPACE', workspace: 'm' })
  await t.rejects(apply(tree({ x: 'p' }, node('x', { edgesIn: [{ spec: 'file:p' }] })), { path }),
    { code: 'EPATCHNONREGISTRY', node: 'x' })
  for (const [file, code] of [['dir', 'EPATCHNOTFOUND'], ['missing', 'EPATCHNOTFOUND'],
    ['../file', 'EPATCHUNSAFE'], ['link', 'EPATCHUNSAFE']]) {
    await t.rejects(apply(tree({ x: file }, x), { path }), { code, path: file })
  }
  const failure = Object.assign(new Error('stale'), { code: 'ESTALE' })
  const reader = inject(impl, { 'arb-discovery.cjs': { read: () => { throw failure } } })
  await t.rejects(reader.resolvePatchedDependencies(tree({ x: 'q.patch' }, x), { path }), failure)
})
