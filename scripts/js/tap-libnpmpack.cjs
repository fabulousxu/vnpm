'use strict'

const t = require('tap')
const { resolve, join } = require('node:path')
const { readFileSync, writeFileSync } = require('node:fs')
const pack = require('../vnpm-adapter/workspaces/libnpmpack')

t.test('structured arguments and unsupported types', async t => {
  const root = t.testdir({ package: { 'package.json': '{"name":"p","version":"1.0.0"}' } })
  const a = await pack({ raw: { raw: './package' }, where: root })
  const b = await pack({ name: 'foo', rawSpec: './package', where: root, fetchSpec: 'elsewhere' })
  t.same(a, b)
  t.equal(a.resolved, join(root, 'package'))
  const cyclic = {}
  cyclic.raw = cyclic
  for (const arg of [null, 1, {}, { name: 2, rawSpec: 'file:.' }, { name: 'p', rawSpec: 1 },
    { where: 2, raw: './p' }, cyclic]) {
    await t.rejects(pack(arg), Error)
  }
  await t.rejects(pack(resolve(root, 'absent.tgz')), { code: 'ENOENT' })
  await t.rejects(pack('https://no.test/x.tgz', { offline: true, retry: { retries: 0 } }), { code: 'ENOTCACHED' })
  const file = join(root, 'p.tgz')
  writeFileSync(file, a)
  const c = await pack(file, { dryRun: false, packDestination: root })
  t.same(readFileSync(join(root, 'p-1.0.0.tgz')), c)
  t.equal(c.resolved, file)
})

t.test('path diagnostics retain the original error and the requested package', async t => {
  for (const name of ['p', '@s/p']) {
    await t.rejects(pack({ name, rawSpec: './a.tgz', where: 3 }), {
      raw: './a.tgz', spec: { name, where: 3 }, originalError: { code: 'ERR_INVALID_ARG_TYPE' },
    })
  }
  const inject = require('./fixtures/vnpm-inject.cjs')
  const other = inject('libnpmpack', { 'pack-input.cjs': async () => ['unknown', 'x', {}] })
  await t.rejects(other(), { code: 'EAPIPROTOCOL' })
})

t.test('comparison input uses the argument directory before the caller default', async t => {
  const input = require('../vnpm-adapter/workspaces/pack-input.cjs')
  const root = t.testdir({})
  const first = await input('./dir', { where: root }, true)
  const next = await input({ raw: './dir', where: root }, { where: '/' }, true)
  t.same(first, next)
  t.equal(first[0], 'directory')
  t.equal(first[2].fetch, join(root, 'dir'))
  t.equal(first[2].hooks, false)
  t.equal(first[2].write, false)
})

t.test('foreground preparation gets the local package identity', async t => {
  const scripts = { prepare: 'printf "%s" "$npm_package_resolved" > ran' }
  const root = t.testdir({ 'package.json': JSON.stringify({ name: 'p', version: '1.0.0', scripts }) })
  const bytes = await pack(root, { foregroundScripts: true, ignoreScripts: false })
  t.equal(bytes.resolved, root)
  t.equal(readFileSync(join(root, 'ran'), 'utf8'), root)
})
