'use strict'

const t = require('tap')
const nock = require('nock')
const fs = require('node:fs')
const { execFileSync } = require('node:child_process')
const { pathToFileURL } = require('node:url')
const { join } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const { withTmp, extract } = require('../vnpm-adapter/workspaces/arb-ideal-extract.cjs')
const pack = require('../vnpm-adapter/workspaces/libnpmpack')
nock.disableNetConnect()

const options = { ignoreScripts: true, retry: { retries: 0 }, preferOnline: true }
const unsafe = { code: 'EPACKUNSAFE' }

t.test('complete tree reads an archive once and removes it after inspection', async t => {
  const name = 'bundle'
  const version = '1.0.0'
  const pkg = { name, version, bundleDependencies: ['dep'], dependencies: { dep: '1' } }
  const child = { name: 'dep', version }
  const path = 'node_modules/dep/package.json'
  const root = t.testdir({ project: { 'package.json': JSON.stringify(pkg),
    node_modules: { dep: { 'package.json': JSON.stringify(child) } } } })
  const dir = join(root, 'project')
  const cache = join(root, 'cache')
  const file = join(root, 'demo.tgz')
  const bytes = await pack(dir, options)
  fs.writeFileSync(file, bytes)
  const base = 'https://registry.test'
  const registry = base + '/'
  const tarball = registry + 'demo.tgz'
  const { integrity } = bytes
  const server = nock(base)
  t.teardown(() => server.done())
  server.get('/demo.tgz').twice().reply(200, bytes)
  const entry = { ...pkg, dist: { tarball, integrity } }
  const doc = { name, versions: { [version]: entry }, 'dist-tags': { latest: version } }
  const packumentCache = new Map([['full:' + registry + name, doc]])
  for (const raw of [tarball, file, dir, name]) {
    const opts = { ...options, registry, cache, packumentCache, fullMetadata: true,
      integrity: raw === dir ? null : integrity, tmpPrefix: 'test-' }
    const result = await withTmp(cache, opts, async pathName => {
      t.match(pathName, /\/tmp\/test-[a-zA-Z0-9]{6}$/)
      const result = await extract(raw, pathName, opts)
      t.same(JSON.parse(fs.readFileSync(join(pathName, path), 'utf8')), child)
      await t.rejects(extract(raw, pathName, opts), unsafe)
      return result
    })
    t.equal(result.resolved, raw === name ? tarball : raw)
    t.equal(result.integrity, integrity)
    t.same(fs.readdirSync(join(cache, 'tmp')), [])
  }
})

t.test('temporary directory ownership, errors and pinned local Git', async t => {
  const pkg = { name: 'demo', version: '1.0.0' }
  const root = t.testdir({ repo: { 'package.json': JSON.stringify(pkg) } })
  const cache = join(root, 'cache')
  const dir = join(root, 'repo')
  const git = (...args) => execFileSync('/usr/bin/git', args, { cwd: dir }).toString().trim()
  git('init', '-q', '-b', 'main')
  git('add', '.')
  git('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-qm', 'fixture')
  const raw = 'git+' + pathToFileURL(dir) + '#' + git('rev-parse', 'HEAD')
  const opts = { ...options, cache, offline: true }
  const info = await withTmp(cache, opts, async path => {
    const result = await extract(raw, path, opts)
    t.same(JSON.parse(fs.readFileSync(join(path, 'package.json'), 'utf8')), pkg)
    return result
  })
  t.equal(info.resolved, raw)
  const fail = new Error('inspection')
  await t.rejects(withTmp(cache, {}, () => { throw fail }), fail)
  t.same(fs.readdirSync(join(cache, 'tmp')), [])
  await t.rejects(extract(raw, dir, opts), unsafe)
  await t.rejects(withTmp(cache, { tmpPrefix: 'a/b' }, () => t.fail('invalid prefix')), unsafe)
  const bad = inject('arb-ideal-extract.cjs', { 'arb-ideal-fetch.cjs': { route: () => ['other'] } })
  await t.rejects(bad.withTmp(cache, {}, path => bad.extract(raw, path, opts)), { code: 'EAPIPROTOCOL' })
  let changed
  await t.rejects(withTmp(cache, {}, path => {
    changed = path
    fs.renameSync(path, path + '-first')
    fs.mkdirSync(path)
    fs.writeFileSync(join(path, 'retained'), 'data')
  }), unsafe)
  t.equal(fs.readFileSync(join(changed, 'retained'), 'utf8'), 'data')
  t.same(fs.readdirSync(changed + '-first'), [])
})
