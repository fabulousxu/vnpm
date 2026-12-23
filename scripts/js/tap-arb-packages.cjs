'use strict'

const t = require('tap')
const nock = require('nock')
const { createHash } = require('node:crypto')
const { readFileSync } = require('node:fs')
const { join } = require('node:path')
const pack = require('../vnpm-adapter/workspaces/libnpmpack')
const { send } = require('../vnpm-adapter/workspaces/binary.cjs')
const opts = { retry: { retries: 0 }, ignoreScripts: true }
nock.disableNetConnect()

t.test('compare local and registry packages with a non-bundled override', async t => {
  const name = 'demo'
  const version = '1.0.0'
  const pkg = { name, version, dependencies: { child: '1' }, bundleDependencies: ['child'],
    overrides: { absent: '2' } }
  const root = t.testdir({ src: { 'package.json': JSON.stringify(pkg) } })
  const bytes = await pack(join(root, 'src'), { ...opts, dryRun: false, packDestination: root })
  t.same(readFileSync(join(root, 'demo-1.0.0.tgz')), Buffer.from(bytes))
  const site = 'https://registry.test'
  const dist = { tarball: site + '/demo.tgz', integrity: bytes.integrity }
  const mock = nock(site)
  t.teardown(() => mock.done())
  mock.get('/demo.tgz').twice().reply(200, bytes)
  const direct = await pack(dist.tarball, opts)
  t.same(Buffer.from(direct), Buffer.from(bytes))
  t.equal(direct.resolved, dist.tarball)
  t.equal(direct.integrity, null)
  mock.get('/demo').reply(200, { name, 'dist-tags': { latest: version },
    versions: { [version]: { ...pkg, dist } } })
  mock.get('/demo.tgz').reply(200, bytes)
  const result = await pack(name, { ...opts, registry: site + '/' })
  t.same(Buffer.from(result), Buffer.from(bytes))
  t.equal(result.integrity, dist.integrity)
  t.equal(result.resolved, dist.tarball)
})

t.test('pinned hosted fixture uses the same archive for both reads without cache', async t => {
  const id = '1'.repeat(40)
  const sample = readFileSync(join(__dirname, 'fixtures/git-test.tgz'))
  const mock = nock('https://codeload.github.com')
  t.teardown(() => mock.done())
  mock.get('/test/test/tar.gz/' + id).twice().reply(200, sample)
  const result = await pack('test/test#' + id, opts)
  const { metadata: [pkg, digest] } = await send('pack.inspect', null, result)
  t.type(pkg.name, 'string')
  t.equal(pkg.name, 'test')
  t.equal(pkg.version, '1.0.0')
  t.equal(digest, createHash('sha512').update(result).digest('base64'))
  const pin = 'sha512-' + digest
  t.equal(result.integrity, pin)
  t.match(result.resolved, new RegExp('#' + id + '$'))
})
