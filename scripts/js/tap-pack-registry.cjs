'use strict'

const t = require('tap')
const nock = require('nock')
const { createHash } = require('node:crypto')
const { Readable } = require('node:stream')
const inject = require('./fixtures/vnpm-inject.cjs')
const docs = require('../vnpm-adapter/workspaces/packument.cjs')
const remote = require('../vnpm-adapter/workspaces/pack-remote.cjs')
const { pick, failure } = require('../vnpm-adapter/workspaces/pack-pick.cjs')
const { inspect } = require('../vnpm-adapter/workspaces/pack-registry.cjs')
const { plan } = require('../vnpm-adapter/workspaces/pack-source.cjs')
const site = 'https://registry.test'
const registry = site + '/r/'
const options = { registry, retry: { retries: 0 } }
const dist = { tarball: registry + 'test.tgz' }
const version = '1.0.0'
const pkg = { name: 'p', version, dist }
const entry = { name: 'p', rawSpec: '1.0.0' }
const doc = (fields = {}) => ({
  name: 'p', 'dist-tags': { latest: version }, versions: { [version]: { ...pkg, ...fields } },
})
nock.disableNetConnect()

t.test('metadata cache, content length and install-v1 negotiation', async t => {
  const request = signed => docs.request(entry, options, signed)
  const server = nock(site)
  t.teardown(() => server.done())
  const cache = new Map()
  const opts = { ...options, packumentCache: cache }
  const ticket = await request(false)
  const payload = JSON.stringify(doc())
  server.get('/r/p').reply(404, '{}')
  server.get('/r/p').reply(200, payload, { 'content-length': String(payload.length) })
  const data = await docs.read(ticket, opts)
  t.equal(data._contentLength, payload.length)
  t.equal(await docs.read(ticket, opts), data)
  t.equal(cache.get(ticket.key), data)
  for (const [full, status, count] of [[true, 404, 1], [false, 404, 2], [false, 403, 1]]) {
    cache.clear()
    server.get('/r/p').times(count).reply(status, '{}')
    await t.rejects(docs.read(await request(full), opts), { code: 'E' + status })
    t.equal(cache.size, 0)
  }
  server.get('/r/p').reply(200, '{')
  await t.rejects(docs.read(ticket, opts), { type: 'invalid-json' })
})

t.test('version selection preserves object identity, copies and references in exceptions', async t => {
  const before = new Date('2024-01-01')
  const empty = { name: 'p', versions: {} }
  await t.rejects(pick(empty, '*', { before }), { code: 'ENOVERSIONS', before })
  const data = doc({ bin: './cli' })
  const original = data.versions[version]
  const copy = await pick(data, version, { avoid: '*', nodeVersion: '24.0.0' })
  t.not(copy, original)
  t.equal(copy._shouldAvoid, true)
  t.equal(copy.dist, original.dist)
  t.same(copy.bin, { p: 'cli' })
  t.equal(original.bin, './cli')
  const staged = { ...pkg, version: '2.0.0' }
  data.stagedVersions = { versions: { '2.0.0': staged } }
  t.equal(await pick(data, '2.0.0', { includeStaged: true }), staged)
  await t.rejects(pick(data, '3', {}), { code: 'ETARGET', distTags: data['dist-tags'] })
  await t.rejects(pick(data, '*', { avoid: '*', avoidStrict: true }), { code: 'ETARGET', avoid: '*' })
  t.equal(failure({ code: 'E403', message: 'blocked' }, data, {}).code, 'E403')
  t.notOk(Object.hasOwn(failure({ message: 'invalid' }, data, {}), 'code'))
  const fresh = inject('pack-pick.cjs', { 'bridge.cjs': { call: async () => [true, null, pkg] } })
  t.equal(await fresh.pick({}, '*', {}), pkg)
})

t.test('edits retain nested references and reject unexpected commands', async t => {
  const deps = { p: '1', q: '3' }
  const scripts = { prepare: 'true', skip: 1 }
  const bundledDependencies = ['q']
  const data = doc({ dependencies: deps, optionalDependencies: { p: '2' }, scripts, bundledDependencies })
  data.versions['1.1.0'] = { ...pkg, version: '1.1.0', dist: { ...dist } }
  const result = await inspect(entry, data, options, registry)
  t.same(deps, { q: '3' })
  t.same(scripts, { prepare: 'true' })
  t.equal(result.pkg.scripts, scripts)
  t.equal(result.pkg.bundleDependencies, bundledDependencies)
  t.notOk(Object.hasOwn(result.pkg, 'bundledDependencies'))
  const bad = inject('pack-registry.cjs', {
    'bridge.cjs': { call: async () => [dist.tarball, [['invalid', 'key']]] },
  })
  await t.rejects(bad.inspect(entry, doc(), options, registry), { code: 'EAPIPROTOCOL' })
})

t.test('download integrity events, cache and restricted origins', async t => {
  const bytes = Buffer.from('content')
  const hash = 'sha512-' + createHash('sha512').update(bytes).digest('base64')
  const raw = await plan(dist.tarball, options)
  const located = await remote.locate(raw, options, hash)
  const { target } = located
  const opts = { ...options, headers: { private: 'secret' }, userAgent: 'fixture', pkgid: 'custom' }
  await t.rejects(remote.prepare(located, opts, registry), { code: 'EAPIPROTOCOL' })
  const result = await remote.prepare(target, opts, 'https://other.test/')
  t.notOk(result.options.headers.private)
  t.equal(result.options.headers['pacote-integrity'], hash)
  const a = await remote.prepare(target, opts, registry)
  t.equal(a.options.headers['pacote-pkg-id'], 'custom')
  const sendPrepared = async () => {
    const body = Readable.from((async function * () {
      body.emit('integrity', hash)
      yield bytes
    })())
    return { body }
  }
  const lib = inject('pack-remote.cjs', { 'registry.cjs': { sendPrepared } })
  for (const integrity of [null, hash]) {
    const descriptor = await remote.locate(raw, options, integrity)
    const file = await lib.transfer({ ...descriptor, scope: registry }, opts, integrity)
    t.same(file, bytes)
    t.equal(file.integrity, hash)
  }
})
