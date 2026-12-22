'use strict'

const t = require('tap')
const { join } = require('node:path')
const { readFileSync } = require('node:fs')
const { createHash } = require('node:crypto')
const nock = require('nock')
const inject = require('./fixtures/vnpm-inject.cjs')
const source = require('../vnpm-adapter/workspaces/exec-manifest.cjs')
const { request } = require('../vnpm-adapter/workspaces/exec-match.cjs')
const transport = require('../vnpm-adapter/workspaces/diff-fetch.cjs')
const pack = require('../vnpm-adapter/workspaces/libnpmpack')

nock.disableNetConnect()

t.test('exec manifests retain archive and Git identity for a subsequent caller', async t => {
  const pkg = { name: 'cli', version: '1.0.0', bin: { cli: './cmd' } }
  const path = t.testdir({
    cli: { 'package.json': JSON.stringify(pkg), cmd: 'echo cli' },
    bundled: { 'package.json': JSON.stringify({ ...pkg, bundledDependencies: ['d'], dependencies: { d: '*' },
      overrides: { other: '1' } }) },
  })
  const dir = join(path, 'cli')
  const opts = { ignoreScripts: true, retry: { retries: 0 } }
  const cached = { ...opts, cache: join(path, 'cache') }
  const bytes = await pack(dir, { ...opts, dryRun: false, packDestination: path })
  const archive = join(path, 'cli-1.0.0.tgz')
  const compare = async (spec, options, equal = true) => {
    const meta = await source(request(spec), options)
    const data = await transport.tarball(meta._resolved, options, meta)
    t.ok(data.length)
    if (equal) {
      t.equal(meta.name, 'cli')
      t.same(Buffer.from(data), Buffer.from(bytes))
    }
    return meta
  }
  const local = await compare(dir, opts)
  await compare(dir, { ...cached, ignoreScripts: false })
  await compare(archive, opts)
  t.ok((await pack(join(path, 'bundled'), opts)).length)
  await t.rejects(transport.tarball(local._resolved, opts, { ...local }), { code: 'EDIFFSOURCE' })
  await t.rejects(transport.tarball(dir + '-moved', opts, local), { code: 'EDIFFSOURCE' })

  const host = 'https://archive.test'
  const dist = { tarball: host + '/cli.tgz', integrity: 'sha512-' + createHash('sha512').update(bytes).digest('base64') }
  const doc = { name: pkg.name, 'dist-tags': { latest: pkg.version },
    versions: { [pkg.version]: { ...pkg, dist } } }
  const registry = nock(host)
  t.teardown(() => registry.done())
  registry.get('/cli.tgz').twice().reply(200, bytes)
  await compare(dist.tarball, opts)
  registry.get('/cli').twice().reply(200, doc)
  registry.get('/cli.tgz').twice().reply(200, bytes)
  await compare('cli', { ...opts, registry: host + '/', allowRemote: 'none' })
  t.same(Buffer.from(await pack('cli', { ...opts, registry: host + '/' })), Buffer.from(bytes))

  const id = '1'.repeat(40)
  const spec = 'test/test#' + id
  const server = nock('https://codeload.github.com')
  t.teardown(() => server.done())
  const sample = readFileSync(join(__dirname, 'fixtures/git-test.tgz'))
  server.get('/test/test/tar.gz/' + id).times(6).reply(200, sample)
  t.ok((await pack(spec, opts)).length)
  await compare(spec, opts, false)
  await compare(spec, cached, false)
})

t.test('invalid backend variants do not select a different source', async t => {
  const dir = t.testdir({ 'package.json': '{"name":"cli","version":"1.0.0"}' })
  const badInput = { 'pack-input.cjs': async () => ['bad', '.', {}] }
  const bad = inject('diff-fetch.cjs', badInput)
  await t.rejects(bad.manifest(dir, {}), { code: 'EAPIPROTOCOL' })
  await t.rejects(inject('libnpmpack', badInput)(dir), { code: 'EAPIPROTOCOL' })
  const odd = inject('diff-fetch.cjs', { 'bridge.cjs': { call: async () => ({ type: 'bad' }) } })
  await t.rejects(odd.tarball(dir, {}, await odd.manifest(dir, {})), { code: 'EAPIPROTOCOL' })
})
