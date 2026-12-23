'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { createTwoFilesPatch } = require('diff')
const inject = require('./fixtures/vnpm-inject.cjs')
const apply = require('../vnpm-adapter/workspaces/arb-reify-patch.cjs')
const { patchIntegrity } = require('../vnpm-adapter/workspaces/arborist/lib/patch.js')
const patch = createTwoFilesPatch('a/f', 'b/f', 'one\n', 'two\n')

const sample = t => {
  const path = t.testdir({ node_modules: { dep: { f: 'one\n' } }, 'case.patch': patch })
  const arb = { path, options: {} }
  const registration = { path: 'case.patch', integrity: patchIntegrity(patch) }
  const node = { path: resolve(path, 'node_modules/dep'), name: 'dep', patched: registration }
  const file = resolve(node.path, 'f')
  return { node, arb, registration, file }
}

t.test('load registered bytes after unpacking, including a change since resolution', async t => {
  const { node, arb, registration, file } = sample(t)
  node.patched = null
  await apply(arb, node)
  t.equal(fs.readFileSync(file, 'utf8'), 'one\n')
  node.patched = registration
  await apply(arb, node)
  t.equal(fs.readFileSync(file, 'utf8'), 'two\n')
  t.equal(node.patched, registration)
  arb.options.ignorePatchFailures = true
  fs.writeFileSync(resolve(arb.path, registration.path), patch + '\n')
  await t.rejects(apply(arb, node), { code: 'EPATCHINTEGRITY', path: 'case.patch', node: 'dep' })
  registration.integrity = null
  await t.rejects(apply(arb, node), { code: 'EPATCHINTEGRITY' })
  registration.path = 'missing'
  await t.rejects(apply(arb, node), { code: 'EPATCHNOTFOUND', path: 'missing', node: 'dep' })
  registration.path = 'node_modules'
  await t.rejects(apply(arb, node), { code: 'EPATCHNOTFOUND' })
  fs.symlinkSync('case.patch', resolve(arb.path, 'alias'))
  registration.path = 'alias'
  await t.rejects(apply(arb, node), { code: 'EPATCHUNSAFE' })
  t.equal(fs.readFileSync(file, 'utf8'), 'two\n')
  t.equal(node.patched, registration)
})

t.test('ignore only a failed application outside the linked store', async t => {
  const { node, arb, registration, file } = sample(t)
  fs.writeFileSync(file, 'different\n')
  await t.rejects(apply(arb, node), { code: 'EPATCHFAILED', file: 'f' })
  t.equal(node.patched, registration)
  arb.options.ignorePatchFailures = true
  node.isInStore = true
  await t.rejects(apply(arb, node), { code: 'EPATCHFAILED', node: 'dep', path: 'case.patch',
    message: 'Cannot skip the failed patch for dep under install-strategy=linked. ' +
      'Fix the patch or install with a different strategy.' })
  t.equal(node.patched, registration)
  node.isInStore = false
  await apply(arb, node)
  t.equal(node.patched, null)
  t.equal(fs.readFileSync(file, 'utf8'), 'different\n')
})

t.test('read and transport errors retain identity', async t => {
  const { node, arb, registration } = sample(t)
  arb.options.ignorePatchFailures = true
  const stale = Object.assign(new Error('stale'), { code: 'ESTALE' })
  const failed = Object.assign(new Error('channel'), { code: 'EAPIPROCESS' })
  const unreadable = inject('arb-reify-patch.cjs', { 'arb-discovery.cjs': { read: () => { throw stale } } })
  const unavailable = inject('arb-reify-patch.cjs', {
    'arborist/lib/patch.js': { applyPatchToDir: async () => { throw failed } },
  })
  t.equal(await unreadable(arb, node).catch(e => e), stale)
  t.equal(await unavailable(arb, node).catch(e => e), failed)
  t.equal(node.patched, registration)
})
