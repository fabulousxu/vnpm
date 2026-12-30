'use strict'

const t = require('tap')
const { EventEmitter } = require('node:events')
const { join } = require('node:path')
const { createHash } = require('node:crypto')
const { Readable } = require('node:stream')
const inject = require('./fixtures/vnpm-inject.cjs')
const { header, decode, send, capacity } = require('../vnpm-adapter/workspaces/binary.cjs')
const { verify } = require('../vnpm-adapter/workspaces/pack-digest.cjs')
const { collect } = require('../vnpm-adapter/workspaces/pack-remote.cjs')
const { prepare } = require('../vnpm-adapter/workspaces/tree-options.cjs')
const { merge } = require('../vnpm-adapter/workspaces/pack-claims.cjs')
const store = require('../vnpm-adapter/workspaces/pack-store.cjs')
const protocol = { code: 'EAPIPROTOCOL' }
const size = { code: 'EAPISIZE' }

t.test('binary frames require exact byte counts', async t => {
  t.throws(() => header(0, capacity + 1), size)
  t.throws(() => header(2 ** 26 + 1, 0), size)
  for (const raw of [Buffer.alloc(7), header(1, 0), header(0, 1),
    Buffer.from('ffffffff00000000', 'hex'), Buffer.from('00000000ffffffff', 'hex')]) {
    t.throws(() => decode(raw), protocol)
  }
  await t.rejects(send('pack.verify', null, 'x'), protocol)
  const input = Buffer.from('sample')
  const stream = Readable.from([input])
  await t.rejects(collect(stream, 2), size)
  t.ok(stream.destroyed)
})

t.test('transport failure, invalid UTF-8, child diagnostics and pipe errors', async t => {
  const pipe = Object.assign(new Error('write'), { code: 'EPIPE' })
  const failure = new Error('process failed')
  const malformed = Buffer.concat([header(1, 0), Buffer.of(255)])
  for (const [error, broken, err, expected] of [
    [failure, false, '', failure], [null, true, '', pipe], [null, false, 'output', { code: 'EAPIPROCESS' }],
    [null, false, '', protocol],
  ]) {
    const execFile = (name, args, opts, done) => {
      const stdin = new EventEmitter()
      const chunks = []
      stdin.write = value => chunks.push(value)
      stdin.end = value => {
        const data = Buffer.concat([...chunks, value])
        t.equal(data.readUInt32BE(4), value.length)
        t.equal(data.readUInt32BE(0), chunks[1].length)
        if (broken) {
          stdin.emit('error', pipe)
        }
        done(error, malformed, Buffer.from(err))
      }
      return { stdin }
    }
    const api = inject('binary.cjs', { 'node:child_process': { execFile } })
    await t.rejects(api.send('read', null, Buffer.of(1)), expected)
  }
})

t.test('digest failures, sizes, immutable cache lookup and destination errors', async t => {
  const path = t.testdir()
  const data = Buffer.from('sample')
  const sri = bytes => 'sha512-' + createHash('sha512').update(bytes).digest('base64')
  const integrity = sri(data)
  await t.rejects(verify(data, sri('changed')), { code: 'EINTEGRITY', algorithm: 'sha512', expected: Array })
  for (const claim of [null, integrity]) {
    await t.rejects(verify(data, claim, { size: 3 }), { code: 'EBADSIZE', expected: 3 })
  }
  await t.rejects(verify(data, integrity, { algorithms: ['unsupported'] }), { code: 'ENOTSUP' })
  for (const extra of [{ cache: path }, { verifySignatures: true }, { verifyAttestations: true }]) {
    const info = await merge({ integrity }, { integrity, ...extra })
    t.equal(info.input[2], true)
    t.equal(info.claim, integrity)
  }
  const value = Object.assign(data, { integrity, from: 'file:/fixture.tgz' })
  await store.put(value, path)
  t.same((await store.get(path, integrity)).body, data)
  const pkg = { name: 'p', version: '1.0.0' }
  await t.rejects(store.write(value, pkg, join(path, 'missing'), false), { code: 'ENOENT', errno: -2 })
  await t.rejects(store.write(value, pkg, path, true), protocol)
})

t.test('tree constructor validates registry, lockfile and install options', t => {
  t.throws(() => prepare(null), TypeError)
  t.throws(() => prepare({ lockfileVersion: Infinity }), TypeError)
  t.throws(() => prepare({ saveType: 'other' }), Error)
  const path = t.testdir()
  t.equal(prepare({ cache: path, packumentCache: {}, workspaces: ['p'], path }), path)
  t.equal(prepare({ registry: 'https://reg.test', lockfileVersion: 3 }), process.cwd())
  t.end()
})

t.test('the SSH agent belongs only to network Git readers', async t => {
  const saved = process.env.SSH_AUTH_SOCK
  const agent = join(t.testdir(), 'fixture-agent')
  const environments = []
  const stop = new Error('recorded before spawn')
  const api = inject('binary.cjs', {
    'node:child_process': { execFile: (_cmd, _args, opts) => {
      environments.push(opts.env.SSH_AUTH_SOCK)
      throw stop
    } },
  })
  try {
    process.env.SSH_AUTH_SOCK = agent
    for (const method of ['pack.gitNetwork', 'arb.gitManifest', 'pack.gitStore', 'pack.verify']) {
      await t.rejects(api.send(method, null), stop)
    }
    delete process.env.SSH_AUTH_SOCK
    await t.rejects(api.send('pack.gitNetwork', null), stop)
    t.strictSame(environments, [agent, agent, undefined, undefined, undefined])
  } finally {
    if (saved === undefined) {
      delete process.env.SSH_AUTH_SOCK
    } else {
      process.env.SSH_AUTH_SOCK = saved
    }
  }
})
