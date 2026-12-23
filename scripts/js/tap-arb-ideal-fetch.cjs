'use strict'

const t = require('tap')
const nock = require('nock')
const { join } = require('node:path')
const { readFileSync, writeFileSync } = require('node:fs')
const { pathToFileURL } = require('node:url')
const { execFileSync } = require('node:child_process')
const inject = require('./fixtures/vnpm-inject.cjs')
const { manifest, route } = require('../vnpm-adapter/workspaces/arb-ideal-fetch.cjs')
const { parse, resolve } = require('../vnpm-adapter/workspaces/arb-spec.cjs')
const pack = require('../vnpm-adapter/workspaces/libnpmpack')
const opts = { ignoreScripts: true, retry: { retries: 0 } }
nock.disableNetConnect()

t.test('directory, Git repository and archive supply dependencies and formatting', async t => {
  const pkg = { name: 'demo', version: '1.0.0', dependencies: { a: '^1' }, resolved: 'field',
    directories: { bin: 'bin' }, scripts: ['true', 0] }
  const root = t.testdir({ a: { 'package.json': JSON.stringify(pkg, null, '\t'), bin: { cli: 'file' } } })
  const dir = join(root, 'a')
  const git = (...args) => execFileSync('/usr/bin/git', args, { cwd: dir }).toString().trim()
  git('init', '-q', '-b', 'main')
  git('add', '.')
  git('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-qm', 'fixture')
  const id = git('rev-parse', 'HEAD')
  const url = 'git+' + pathToFileURL(dir)
  const bytes = await pack(dir, opts)
  const file = join(root, 'p.tgz')
  writeFileSync(file, bytes)
  for (const [raw, target] of [['./a', dir], ['./p.tgz', file], [url, url + '#' + id]]) {
    const spec = resolve('demo', raw, root)
    const result = await manifest(spec, { ...opts, offline: true })
    t.equal(result._resolved, target)
    t.equal(result.resolved, 'field')
    t.same(result.dependencies, pkg.dependencies)
    t.same(result.bin, { cli: 'bin/cli' })
    t.equal(result[Symbol.for('indent')], '\t')
    t.equal(result[Symbol.for('newline')], '\n')
    t.equal(result.scripts[0], 'true')
    t.equal(result.scripts.length, 2)
    t.notOk(1 in result.scripts)
  }
  const arg = parse('./a', root)
  arg.fetchSpec = file
  t.equal(route(arg, opts)[2].fetch, dir)
  t.equal((await manifest(arg, { ...opts, integrity: bytes.integrity }))._integrity, bytes.integrity)
  await t.rejects(manifest(arg, { ...opts, _isRoot: true, allowDirectory: 'none' }), { code: 'EALLOWDIRECTORY' })
  t.equal(route({ raw: './a' }, { where: root })[2].fetch, dir)
  t.equal(route({ raw: 'demo' }, {})[0], 'registry')
})

t.test('cached registry document, simulated direct archive and pinned Git archives', async t => {
  const site = 'https://registry.test'
  const registry = site + '/'
  const version = '1.0.0'
  const pkg = { name: 'demo', version, dist: { tarball: registry + 'demo.tgz' } }
  const doc = { name: pkg.name, 'dist-tags': { latest: version }, versions: { [version]: pkg } }
  const packumentCache = new Map([['full:' + registry + 'demo', doc]])
  t.equal(await manifest(parse('demo'), { ...opts, fullMetadata: true, registry, packumentCache }), pkg)
  const root = t.testdir()
  const bytes = readFileSync(join(__dirname, 'fixtures/git-test.tgz'))
  const mock = nock(site)
  t.teardown(() => mock.done())
  mock.get('/demo.tgz').reply(200, bytes)
  const direct = await manifest(parse(pkg.dist.tarball), opts)
  t.equal(direct.name, 'test')
  t.equal(direct._from, pkg.dist.tarball)
  const id = '1'.repeat(40)
  const hosted = nock('https://codeload.github.com')
  t.teardown(() => hosted.done())
  hosted.get('/test/test/tar.gz/' + id).twice().reply(200, bytes)
  for (const cache of [undefined, join(root, 'cache')]) {
    const result = await manifest(parse('test/test#' + id), { ...opts, cache })
    t.equal(result.name, 'test')
    t.match(result._resolved, new RegExp('#' + id + '$'))
    t.match(result._integrity, /^sha512-/)
  }
  const bad = inject('arb-ideal-fetch.cjs', { 'arb-client.cjs': { call: () => ['bad', '', {}] } })
  await t.rejects(bad.manifest(parse('demo'), opts), { code: 'EAPIPROTOCOL' })
})

t.test('incomplete dependency manifests cannot provide an install source', async t => {
  const registry = 'https://registry.test/'
  const name = 'demo'
  const key = 'full:' + registry + name
  const request = (extra, fields, dependency) => {
    const pkg = { name, dist: { tarball: registry + 'demo.tgz' }, ...fields }
    const doc = { name, 'dist-tags': { latest: '1.0.0' }, versions: { '1.0.0': pkg } }
    const packumentCache = new Map([[key, doc]])
    return manifest(parse('demo@1'), { ...opts, registry, offline: true,
      fullMetadata: true, packumentCache, ...extra }, dependency)
  }
  const missing = await request({}, { scripts: { install: 'unused' } }, true)
  t.strictSame(missing, { name })
  t.ok(Object.isFrozen(missing))
  const mismatch = { code: 'EMANIFESTMISMATCH' }
  await t.rejects(request({}, {}, false), mismatch)
  await t.rejects(request({}, { name: 'other' }, true), mismatch)
  await t.rejects(request({}, { version: '2.0.0' }, true), mismatch)
  for (const options of [{ verifySignatures: true }, { verifyAttestations: true }]) {
    await t.rejects(request(options, {}, true), mismatch)
  }
  t.equal((await request({}, { version: '1.0.0' }, true)).version, '1.0.0')
})

t.test('dependency metadata keeps custom Git locators without changing the archive reader', async t => {
  const url = 'git+ssh://git@packages.test:a/b/c.git#branch'
  const registry = 'https://registry.test/'
  const name = 'demo'
  const version = '1.1.1'
  const request = (extra, fields, edge) => {
    const pkg = { name, version, dist: { tarball: url }, _resolved: 'unrelated', ...fields }
    const doc = { name, 'dist-tags': { latest: version }, versions: { [version]: pkg } }
    const packumentCache = new Map([['full:' + registry + name, doc]])
    return manifest(parse('demo@1'), {
      ...opts, fullMetadata: true, offline: true, registry, packumentCache, ...extra,
    }, edge)
  }
  const pkg = await request({}, {}, true)
  t.equal(pkg._resolved, url)
  t.equal(pkg._from, 'demo@1')
  t.throws(() => route(parse(name + '@' + pkg._resolved), { allowGit: 'none' }), { code: 'EALLOWGIT' })
  await t.rejects(request({}, {}, false), { code: 'ERR_INVALID_URL' })
  for (const flags of [{ verifySignatures: true }, { verifyAttestations: true }]) {
    await t.rejects(request(flags, {}, true), { code: 'ERR_INVALID_URL' })
  }
  await t.rejects(request({}, { dist: {} }, true), { code: 'EPACKUNSAFE' })
  await t.rejects(request({}, { name: 'other' }, true), { code: 'EMANIFESTMISMATCH' })
})

t.test('broken locator is retained only on a dependency and cannot select an archive', async t => {
  const registry = 'https://registry.test/'
  const name = 'demo'
  const version = '1.1.1'
  const request = (tarball, extra, edge = true) => {
    const pkg = { name, version, dist: { tarball }, _resolved: registry + 'demo.tgz' }
    const doc = { name, 'dist-tags': { latest: version }, versions: { [version]: pkg } }
    const packumentCache = new Map([['full:' + registry + name, doc]])
    return manifest(parse('demo@1'), {
      ...opts, fullMetadata: true, offline: true, registry, packumentCache, ...extra,
    }, edge)
  }
  const invalid = { code: 'ERR_INVALID_URL' }
  for (const value of ['not a locator', 'unknown text 22']) {
    t.equal((await request(value, {}))._resolved, value)
    await t.rejects(request(value, {}, false), invalid)
    await t.rejects(request(value, { verifySignatures: true }), invalid)
    await t.rejects(request(value, { verifyAttestations: true }), invalid)
  }
  await t.rejects(request('a directory/file', {}), invalid)
  await t.rejects(request('file:example file.tgz', {}), invalid)
})
