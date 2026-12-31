'use strict'

const t = require('tap')
const nock = require('nock')
const fs = require('node:fs')
const lib = require('../vnpm-adapter/workspaces/libnpmpublish')

nock.disableNetConnect()
const options = { registry: 'https://publish.test', retry: { retries: 0 } }
const pkg = { name: 'p', version: '1.0.0' }
const data = fs.readFileSync('test/fixtures/npmcli-libnpmpublish-test-1.0.0.tgz')

t.test('invalid inputs and denied requests do not send anything', async t => {
  t.same(Object.keys(lib), ['publish', 'unpublish'])
  for (const [patch, code] of [[{ toJSON: () => pkg }, 'EINVALIDPACKAGEMANIFEST'],
    [{ private: true, toJSON: () => pkg }, 'EPRIVATE'], [{ packageExtensions: false }, 'EPACKAGEEXTENSIONS']]) {
    await t.rejects(lib.publish({ ...pkg, ...patch }, data, options), { code })
  }
  await t.rejects(lib.publish(pkg, 'not a Buffer', options), { code: 'EINVALIDTARBALL' })
  await t.rejects(lib.publish(pkg, data, { ...options, dryRun: true }), { code: 'EDRYRUN' })
  await t.rejects(lib.publish(pkg, data, { ...options, offline: true }), { code: 'ENOTCACHED' })
  const bad = { raw: null }
  bad.raw = bad
  for (const [spec, type] of [[bad, RangeError], [null, TypeError], [{}, TypeError], [3, TypeError]]) {
    await t.rejects(lib.unpublish(spec, options), type)
  }
  for (const spec of [{ name: 1, rawSpec: '*' }, { name: 'p', rawSpec: 1 }, 'p@next']) {
    await t.rejects(lib.unpublish(spec, options), { code: 'EUNPUBLISH' })
  }
})

t.test('unpublish rechecks metadata and guards redirects', async t => {
  const endpoint = nock(options.registry)
  for (const spec of [{ raw: 'p' }, { name: 'p', rawSpec: '*' }]) {
    endpoint.get('/p?write=true').reply(404, { error: 'missing' })
    t.equal(await lib.unpublish(spec, options), true)
  }
  endpoint.get('/p?write=true').reply(200, {})
  t.equal(await lib.unpublish('p', { ...options, dryRun: true }), true)
  endpoint.get('/p?write=true').reply(307, {}, { location: 'https://other.test/p' })
  await t.rejects(lib.unpublish('p', options), /Refusing registry redirect outside its credential scope/)
  endpoint.get('/p?write=true').reply(307, {}, { location: '/p-again' })
  await t.rejects(lib.unpublish('p', options), /Unexpected registry redirect/)
  endpoint.done()
})

const { EventEmitter } = require('node:events')
const { join } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const { send, header, decode, capacity } = require('../vnpm-adapter/workspaces/binary.cjs')
const { call } = require('../vnpm-adapter/workspaces/bridge.cjs')
const { signing } = require('../vnpm-adapter/workspaces/publication-ci.cjs')
const { log } = require('../vnpm-adapter/workspaces/log.cjs')
const main = 'libnpmpublish/lib/publish.js'
const remove = 'libnpmpublish/lib/unpublish.js'
const helper = 'libnpmpublish/lib/provenance.js'
const protocol = { code: 'EAPIPROTOCOL' }

t.test('the publication transport requires exact frame sizes and propagates child failures', async t => {
  t.throws(() => header(0, capacity + 1), { code: 'EAPISIZE' })
  for (const frame of [Buffer.of(1), header(1, 1), Buffer.from('00000000ffffffff', 'hex')]) {
    t.throws(() => decode(frame), protocol)
  }
  await t.rejects(send('publish.prepare', null, []), protocol)
  await t.rejects(send('publish.prepare', null), protocol)
  const cwd = t.testdir()
  await t.rejects(send('publish.prepare', null, data, cwd), protocol)
  for (const status of ['error', 'stdin', 'stderr']) {
    const err = new Error(status)
    const execFile = (bin, args, opts, done) => {
      const stdin = new EventEmitter()
      stdin.write = () => {}
      stdin.end = body => {
        t.same(body, data)
        if (status === 'stdin') {
          stdin.emit('error', err)
        }
        done(status === 'error' ? err : null, null, status === 'stderr' ? 'error' : '')
      }
      return { stdin }
    }
    const stub = inject('binary.cjs', { 'node:child_process': { execFile } })
    await t.rejects(stub.send('publish.prepare', {}, data), status === 'stderr' ? { code: 'EAPIPROCESS' } : err)
  }
})

t.test('publication frames stay isolated from Git jobs on the same transport', async t => {
  const saved = process.env.SSH_AUTH_SOCK
  const fixture = join(t.testdir(), 'unused-agent')
  const observed = []
  const stop = new Error('captured publication environment before spawning')
  const stub = inject('binary.cjs', {
    'node:child_process': { execFile: (_cmd, _args, opts) => {
      observed.push(opts.env)
      throw stop
    } },
  })
  try {
    process.env.SSH_AUTH_SOCK = fixture
    const methods = ['publish.prepare', 'arb.gitManifest', 'publish.subject', 'pack.gitNetwork', 'publish.attach']
    for (const method of methods) {
      await t.rejects(stub.send(method, null, data), stop)
    }
    t.strictSame(observed.map(env => env.SSH_AUTH_SOCK), [undefined, fixture, undefined, fixture, undefined])
    for (const i of [0, 2, 4]) {
      t.equal(Object.hasOwn(observed[i], 'SSH_AUTH_SOCK'), false)
    }
  } finally {
    if (saved === undefined) {
      delete process.env.SSH_AUTH_SOCK
    } else {
      process.env.SSH_AUTH_SOCK = saved
    }
  }
})

t.test('unstable and non-regular sources never reach verification', async t => {
  const root = t.testdir({ file: '{}' })
  const path = join(root, 'file')
  const { verifyProvenance } = require('../vnpm-adapter/workspaces/libnpmpublish/lib/provenance.js')
  await t.rejects(verifyProvenance({}, root), { code: 'EUNSAFEFILE' })
  fs.truncateSync(path, 2 ** 26 + 1)
  await t.rejects(verifyProvenance({}, path), { code: 'EAPISIZE' })
  for (const length of [2, 3]) {
    let closed = false
    let clock = 0
    const open = async () => ({
      stat: async () => ({ isFile: () => true, ctimeNs: ++clock, size: 2n }),
      read: async (buf, pos) => ({ bytesRead: pos === 0 ? length : 0 }),
      close: async () => { closed = true },
    })
    const file = inject(helper, { 'node:fs/promises': { open } })
    await t.rejects(file.verifyProvenance({}, path), { code: 'ESTALE' })
    t.ok(closed)
  }
  const fixture = 'test/fixtures/valid-bundle.json'
  const bundle = JSON.parse(fs.readFileSync(fixture))
  const [subject] = JSON.parse(Buffer.from(bundle.dsseEnvelope.payload, 'base64')).subject
  const e = new Error('verification refused')
  const fail = inject(helper, { 'sigstore.cjs': { verify: async () => { throw e } } })
  await t.rejects(fail.verifyProvenance(subject, fixture), e)
})

t.test('unexpected native replies cannot advance registry writes', async t => {
  const ready = { metadata: { base: options.registry }, body: Buffer.from('{}') }
  const bad = inject(main, { 'registry-options.cjs': { prepare: () => ({ base: 'changed' }) } })
  await t.rejects(bad(pkg, data, options), /Publication target changed/)
  const select = kind => async () => ({ ...ready, metadata: { ...ready.metadata, kind } })
  const unknown = inject(main, { 'binary.cjs': { send: select('other') } })
  await t.rejects(unknown(pkg, data, { ...options, provenance: true }), /Unexpected provenance mode/)
  const bypass = inject(main, { 'binary.cjs': { send: select('supplied') },
    [helper]: { verifyProvenance: async () => ({}) } })
  await t.rejects(bypass(pkg, data, { ...options, provenanceFile: 'test' }), /Missing provenance attachment/)
  const mismatch = inject(main, { 'binary.cjs': { send: select('generate') },
    'bridge.cjs': { call: async () => '/visibility' },
    'registry-options.cjs': { prepare: () => ({ base: 'changed' }) } })
  await t.rejects(mismatch(pkg, data, { ...options, provenance: true }), /Visibility registry changed/)
  const unexpected = inject(remove, { 'bridge.cjs': {
    call: (method, args) => method === 'withdraw.plan' ? ['POST', '/unsafe'] : call(method, args),
  } })
  const changed = inject(remove, { 'registry-options.cjs': { prepare: (path, opts) => ({ base: opts.method }) },
    'registry.cjs': { sendPrepared: () => ({ json: () => ({ _rev: '1' }) }) } })
  const endpoint = nock(options.registry).get('/p?write=true').reply(200, {})
  await t.rejects(unexpected('p', options), /Unexpected unpublish operation/)
  endpoint.done()
  await t.rejects(changed('p', options), /Registry changed during unpublish/)
})

t.test('signer input and attachment without a transparency entry', async t => {
  const original = process.env
  process.env = { ...original, CI: 'true', GITHUB_ACTIONS: 'true',
    ACTIONS_ID_TOKEN_REQUEST_URL: 'https://id.test/token', GITHUB_RUN_ATTEMPT: '2' }
  t.teardown(() => { process.env = original })
  for (const endpoint of ['http://invalid.test', 'file:///a', 'https://u@sign.test', 'https://sign.test/#x']) {
    t.throws(() => signing({ fulcioURL: endpoint }), { code: 'EPROVENANCE' })
  }
  t.same(signing({ timeout: 1, otp: 'do-not-pass', rekorURL: 'http://127.0.0.1:9' }),
    { timeout: 1, rekorURL: 'http://127.0.0.1:9' })
  const attest = async (payload, payloadType, opts) => ({
    mediaType: 'sigstore', dsseEnvelope: { payload: payload.toString('base64'), payloadType },
    verificationMaterial: { tlogEntries: [] },
  })
  const support = inject(helper, { 'sigstore.cjs': { attest } })
  const item = { name: 'pkg:npm/p@1.0.0', digest: { sha512: 'test' } }
  const bundle = await support.generateProvenance([item])
  t.same(JSON.parse(Buffer.from(bundle.dsseEnvelope.payload, 'base64')).subject, [item])
  const run = inject(main, { [helper]: support })
  const endpoint = nock(options.registry)
    .get('/-/package/p/visibility').reply(200, { public: true })
    .put('/p', body => body._attachments['p-1.0.0.sigstore'].content_type === 'sigstore').reply(201, {})
  const res = await run(pkg, data, { ...options, provenance: true })
  t.equal(res.status, 201)
  t.notOk(Object.hasOwn(res, 'transparencyLogUrl'))
  endpoint.done()
  const logs = []
  const collect = (...args) => logs.push(args)
  process.on('log', collect)
  try {
    log.notice('publish', 'local')
  } finally {
    process.removeListener('log', collect)
  }
  t.same(logs, [['notice', 'publish', 'local']])
})
