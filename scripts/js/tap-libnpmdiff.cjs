'use strict'

const t = require('tap')
const { join } = require('node:path')
const { readFileSync } = require('node:fs')
const api = require('../vnpm-adapter/workspaces/diff-fetch.cjs')
const diff = require('../vnpm-adapter/workspaces/libnpmdiff')
const pack = require('../vnpm-adapter/workspaces/libnpmpack')
const tarball = require('../vnpm-adapter/workspaces/libnpmdiff/lib/tarball.js')
const format = require('../vnpm-adapter/workspaces/libnpmdiff/lib/format-diff.js')
const text = require('../vnpm-adapter/workspaces/libnpmdiff/lib/should-print-patch.js')
const inject = require('./fixtures/vnpm-inject.cjs')

const pkg = { name: 'demo', version: '1.0.0' }
const path = t => t.testdir({
  a: { 'package.json': JSON.stringify(pkg), file: 'a' },
  b: { 'package.json': JSON.stringify(pkg), file: 'b' },
})

t.test('two independent archives and an installed source', async t => {
  const root = path(t)
  const a = join(root, 'a')
  const b = join(root, 'b')
  await pack(a, { dryRun: false, packDestination: root })
  const file = join(root, 'demo-1.0.0.tgz')
  t.equal(await diff([a, file]), '')
  const names = { diffNameOnly: true, diffFiles: ['file'], cache: join(root, 'cache') }
  t.equal(await diff([file, b], names), 'file')
  t.equal(await diff([b, a], { ...names, diffFiles: ['never'] }), '')
  const data = await api.manifest(file, {})
  t.same(Buffer.from(await tarball(data, {})), readFileSync(file))
  await t.rejects(api.tarball('file:./wrong', {}, data), { code: 'EDIFFSOURCE' })
  await t.rejects(tarball({ ...data }, {}), { code: 'EDIFFSOURCE' })
  await t.rejects(diff([file]), { name: 'TypeError', code: 'EDIFFARGS' })
  await t.rejects(diff([a, b], { diffUnified: 2.5 }), { code: 'EDIFF' })
})

t.test('checked byte budget before joining archives', async t => {
  const fake = inject('libnpmdiff', {
    'diff-fetch.cjs': { manifest: async () => pkg },
    'libnpmdiff/lib/tarball.js': async () => ({ length: 0x10000001 }),
  })
  await t.rejects(fake(['a', 'b']), { code: 'EAPISIZE' })
})

t.test('patch options and missing versions', async t => {
  const files = new Set(['a'])
  const refs = new Map([['a/a', { mode: '100644' }]])
  t.match(await format({ files, refs }), 'vundefined..vundefined')
  await t.rejects(format({ files, refs, opts: { diffUnified: 'bad' } }), { code: 'EDIFF' })
  t.ok(await text('a.png', { diffText: true }))
  await t.rejects(text(null), { code: 'ERR_INVALID_ARG_TYPE' })
})

const nock = require('nock')
const { createHash } = require('node:crypto')
nock.disableNetConnect()

t.test('direct URLs and registry-mediated archive downloads', async t => {
  const root = path(t)
  const a = join(root, 'a')
  const bytes = await pack(a)
  const base = 'https://registry.test'
  const url = base + '/demo.tgz'
  const server = nock(base)
  t.teardown(() => server.done())
  const opts = { registry: base + '/', retry: { retries: 0 }, ignoreScripts: true }
  server.get('/demo.tgz').twice().reply(200, bytes)
  t.equal(await diff([a, url], opts), '')
  const integrity = 'sha512-' + createHash('sha512').update(bytes).digest('base64')
  const doc = { name: 'demo', 'dist-tags': { latest: pkg.version },
    versions: { [pkg.version]: { ...pkg, dist: { tarball: url, integrity } } } }
  server.get('/demo').twice().reply(200, doc)
  server.get('/demo.tgz').twice().reply(200, bytes)
  t.equal(await diff(['demo', a], { ...opts, allowRemote: 'none' }), '')
  t.same(Buffer.from(await pack('demo', opts)), Buffer.from(bytes))
})

t.test('use the same hosted archive for inspection and packing', async t => {
  const root = path(t)
  const id = '1'.repeat(40)
  const spec = 'test/test#' + id
  const server = nock('https://codeload.github.com')
  t.teardown(() => server.done())
  const sample = readFileSync(join(__dirname, 'fixtures/git-test.tgz'))
  server.get('/test/test/tar.gz/' + id).times(6).reply(200, sample)
  const opts = { ignoreScripts: true, retry: { retries: 0 } }
  t.ok((await pack(spec, opts)).length)
  const files = await diff([spec, join(root, 'a')], { ...opts, diffNameOnly: true })
  t.match(files, 'file')
  const again = await diff([spec, join(root, 'a')], {
    ...opts, diffNameOnly: true, cache: join(root, 'cache'),
  })
  t.equal(again, files)
})

t.test('bundles, unknown inputs and unexpected replies', async t => {
  const dir = t.testdir({ 'package.json': JSON.stringify({ ...pkg, bundledDependencies: ['x'],
    dependencies: { x: '*' }, overrides: { y: '2' } }) })
  t.ok((await pack(dir)).length)
  const bad = inject('diff-fetch.cjs', { 'pack-input.cjs': async () => ['bad', '.', {}] })
  await t.rejects(bad.manifest('./dir'), { code: 'EAPIPROTOCOL' })
  const odd = inject('diff-fetch.cjs', { 'bridge.cjs': { call: async () => ({ type: 'bad' }) } })
  await t.rejects(odd.tarball(dir, {}, await odd.manifest(dir, {})), { code: 'EAPIPROTOCOL' })
})

t.test('opaque contents use reference equality before patch selection', async t => {
  const versions = { a: '1', b: '2' }
  const data = Buffer.alloc(0)
  const check = (name, a, b) => {
    const refs = new Map([['a/' + name, { content: a, mode: '100644' }],
      ['b/' + name, { content: b, mode: '100644' }]])
    return format({ files: [name], refs, versions })
  }
  t.equal(await check('file.png', data, data), '')
  t.match(await check('file.png', data, Buffer.alloc(0)), 'diff --git')
  await t.rejects(check('file.txt', data, ''), { name: 'TypeError', message: 'value.split is not a function' })
})
