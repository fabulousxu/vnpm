'use strict'

const t = require('tap')
const fs = require('node:fs')
const { createHash } = require('node:crypto')
const { join } = require('node:path')
const { execFileSync } = require('node:child_process')
const inject = require('./fixtures/vnpm-inject.cjs')
const pack = require('../vnpm-adapter/workspaces/libnpmpack')
const source = require('../vnpm-adapter/workspaces/pack-source.cjs')
const download = require('../vnpm-adapter/workspaces/pack-download.cjs')
const file = require('../vnpm-adapter/workspaces/pack-file.cjs')
const { send, capacity } = require('../vnpm-adapter/workspaces/binary.cjs')
const pkg = { name: 'p', version: '1.0.0' }
const sri = data => 'sha512-' + createHash('sha512').update(data).digest('base64')
const protocol = { code: 'EAPIPROTOCOL' }

t.test('directory config, ignore files and pack hooks', async t => {
  const scripts = { prepare: 'printf "%s" "$npm_lifecycle_event" > ran' }
  const root = t.testdir({
    pkg: { 'package.json': JSON.stringify({ ...pkg, scripts }), '.gitignore': 'secret', secret: 'private' },
    rules: 'ran', empty: '', bad: { 'package.json': '{' },
  })
  const path = join(root, 'pkg')
  const globalIgnoreFile = join(root, 'rules')
  const opts = { globalIgnoreFile, prefix: root, workspaces: [path], cache: join(root, 'cache') }
  const events = []
  const listener = (...event) => events.push(event)
  process.on('log', listener)
  let tgz
  try {
    tgz = await pack(path, opts)
  } finally {
    process.off('log', listener)
  }
  t.equal(tgz.integrity, sri(tgz))
  t.equal(fs.readFileSync(join(path, 'ran'), 'utf8'), 'prepare')
  t.ok(events.some(([level, key]) => level === 'silly' && key === 'global-ignore-file'))
  t.ok(events.some(([level, key]) => level === 'warn' && key === 'gitignore-fallback'))
  t.equal(await source.globalRules(join(root, 'missing')), '')
  t.equal(await source.globalRules(join(root, 'empty')), '')
  await t.rejects(source.globalRules(root), { code: 'EISDIR' })
  const b = await pack(path, { ...opts, scriptShell: '/bin/sh', integrity: tgz.integrity })
  t.same(b, tgz)
  t.equal(source.cutoff({ before: new Date(0) }), '1970-01-01T00:00:00.000Z')
  t.equal(source.cutoff({ before: 'invalid', npmCliConfig: [] }), '')
  t.throws(() => source.cutoff({ before: 'invalid' }), TypeError)
  const raw = await source.plan(path, {})
  t.equal(raw.type, 'directory')
  await t.rejects(source.entries(path, pkg, { tree: {} }), { code: 'ENOTSUP' })
  await t.rejects(pack(join(root, 'missing')), { code: 'ENOENT' })
  const bad = join(root, 'bad')
  await t.rejects(pack(bad), { code: 'EJSONPARSE' })
  await t.rejects(source.entries(bad, pkg, {}), { code: 'EJSONPARSE', systemError: SyntaxError })
  await t.rejects(source.entries(root, pkg, {}), { code: 'ENOENT' })
  const broken = inject('pack-source.cjs', { 'node:zlib': { gunzipSync: () => Buffer.of(1) } })
  t.throws(() => broken.compress(Buffer.of(0)), { code: 'TAR_BAD_ARCHIVE' })
  const api = inject('pack-directory.cjs', { 'bridge.cjs': { call: async () => [['bad'], [], []] } })
  await t.rejects(api.build(raw, {}), protocol)
})

t.test('read boundaries, missing parents, new links and large files', async t => {
  const dir = t.testdir({ nonDir: 'x', d: {}, large: '' })
  const transfer = path => file.transfer({ fetch: path, from: path }, {}, null)
  await t.rejects(transfer('relative'), { code: 'EUNSAFEFILE' })
  await t.rejects(transfer(dir), { code: 'EISDIR' })
  await t.rejects(transfer(join(dir, 'nonDir', 'a', 'b')), { code: 'ENOTDIR' })
  await t.rejects(transfer(join(dir, 'missing', 'x')), { code: 'ENOENT' })
  fs.symlinkSync('d', join(dir, 'sym'))
  await t.rejects(transfer(join(dir, 'sym', 'p.tgz')), { code: 'EUNSAFEFILE' })
  const fifo = join(dir, 'fifo')
  execFileSync('/usr/bin/mkfifo', [fifo])
  await t.rejects(transfer(fifo), { code: 'EUNSAFEFILE' })
  const big = join(dir, 'large')
  fs.truncateSync(big, capacity + 1)
  await t.rejects(transfer(big), { code: 'EAPISIZE' })
  for (const key of ['short', 'time', 'size']) {
    let closed = false
    let calls = 0
    const open = async () => ({
      stat: async () => {
        ++calls
        return {
          isFile: () => true, isDirectory: () => false,
          size: key === 'size' ? BigInt(calls) : 1n,
          ctimeNs: key === 'time' ? BigInt(calls) : 1n,
        }
      },
      read: async b => ({ bytesRead: key === 'short' ? 0 : b.fill(0).length }),
      close: async () => { closed = true },
    })
    const lib = inject('pack-file.cjs', { 'node:fs/promises': { open } })
    await t.rejects(lib.transfer({ fetch: big }, {}, null), { code: 'ESTALE' })
    t.ok(closed)
  }
})

t.test('success and failure at both cache boundaries', async t => {
  const root = t.testdir({ pkg: { 'package.json': JSON.stringify(pkg) } })
  const data = await pack(join(root, 'pkg'))
  const fetch = join(root, 'pkg.tgz')
  fs.writeFileSync(fetch, data)
  const cache = join(root, 'cache')
  const entry = { name: 'p', fetch, from: 'file:' + fetch }
  const claim = data.integrity
  const opts = { cache, integrity: claim, size: data.length }
  const a = await download.load(entry, opts, claim, file.transfer)
  t.same(a, data)
  fs.unlinkSync(fetch)
  const never = () => t.fail('unexpected fetch')
  const b = await download.load(entry, opts, claim, never)
  t.same(b, data)
  await t.rejects(download.load(entry, { ...opts, size: 4 }, claim, never), { code: 'EBADSIZE' })
  const fail = Object.assign(new Error('listener stopped'), { code: 'ELOG' })
  for (const [integrity, error] of [[claim, fail], [sri('missing'), AggregateError]]) {
    const listener = () => { throw fail }
    process.on('log', listener)
    try {
      await t.rejects(download.load(entry, opts, integrity, never), error)
    } finally {
      process.off('log', listener)
    }
  }
  for (const code of ['EINTEGRITY', 'EIO']) {
    const get = async () => { throw Object.assign(new Error('cache'), { code }) }
    const load = inject('pack-download.cjs', { 'pack-store.cjs': { get } }).load
    const result = load(entry, opts, claim, async () => 'fresh')
    if (code === 'EINTEGRITY') {
      t.equal(await result, 'fresh')
    } else {
      await t.rejects(result, { code })
    }
  }
  const { metadata: [, pin] } = await send('pack.inspect', null, data)
  for (const schedule of [[['early'], [], []], [[], [], []], [[], ['other'], []], [[], ['archive'], ['bad']]]) {
    const api = inject('pack-download.cjs', { 'pack-directory.cjs': { steps: async () => schedule } })
    await t.rejects(api.finish({ registry: false }, {}, { resolved: fetch, pin }, () => data), protocol)
  }
})

t.test('pack a supplied inventory without constructing another Arborist', async t => {
  const app = t.testdir({
    'package.json': JSON.stringify({ ...pkg, files: ['other'] }),
    other: 'disk default', selected: 'chosen',
    node_modules: {
      a: { 'package.json': JSON.stringify({ ...pkg, name: 'a' }), keep: 'a' },
      library: t.fixture('symlink', '../target'),
    },
    target: { 'package.json': JSON.stringify({ ...pkg, name: 'library' }), keep: 'linked' },
  })
  const reads = []
  const a = {
    package: { files: ['keep'], dependencies: { a: '*' } },
    path: join(app, 'node_modules/a'),
    edgesOut: { get (name) { reads.push(name); return { to: a } } },
  }
  a.target = a
  const library = {
    path: join(app, 'node_modules/library'), isLink: true,
    target: { path: join(app, 'target'), package: {} },
  }
  const edgesOut = new Map([
    ['a', { to: a }], ['library', { to: library }], ['empty', { to: null }],
    ['peer', { peer: true, get dev () { throw new Error('peer.dev must not run') } }],
    ['dev', { dev: true, get to () { throw new Error('dev.to must not run') } }],
  ])
  const tree = { isProjectRoot: true, edgesOut, package: { files: ['selected'] } }
  const opts = { ignoreScripts: true, tree }
  const root = await pack(app, opts)
  tree.package.bundleDependencies = ['a', 'library', 'absent', 'peer', 'dev', 'empty']
  const archive = await pack(app, opts)
  t.notSame(archive, root)
  t.same(reads, ['a', 'a'])
  t.equal(archive.integrity, sri(archive))
  tree.package.bundleDependencies = ['library']
  library.target.path = join(app, 'other')
  await t.rejects(pack(app, opts), { code: 'EINVALIDPACKLIST' })
  await t.rejects(pack(app, { tree: { package: true } }), { code: 'ENOTSUP' })
})
