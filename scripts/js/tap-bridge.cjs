'use strict'

const t = require('tap')
const { EventEmitter } = require('node:events')
const cp = require('node:child_process')
const path = '../vnpm-adapter/workspaces/bridge.cjs'
const { call, callSync, scoped, unpack } = require(path)

t.test('checked frames and bounded errors', async t => {
  const payload = { name: 'Error', code: '', details: {}, message: 'test' }
  for (const frame of [null, [], ['v0', true, null], ['vnpm/1', null, null]]) {
    t.throws(() => unpack(frame), { code: 'EAPIPROTOCOL' })
  }
  for (const data of [null, {}, { ...payload, message: null }, { ...payload, code: 1 },
    { ...payload, details: null }, { ...payload, details: 1 }, { ...payload, details: [] }]) {
    t.throws(() => unpack(['vnpm/1', false, data]), { code: 'EAPIPROTOCOL' })
  }
  for (const error of [TypeError, RangeError, Error]) {
    t.throws(() => unpack(['vnpm/1', false, { ...payload, name: error.name }]), error)
  }
  const details = JSON.parse('{"__proto__":{},"name":"override","stack":0,"syscall":"read"}')
  t.throws(() => unpack(['vnpm/1', false, { ...payload, details, name: 'DataError', code: 'EDATA' }]),
    { name: 'DataError', syscall: 'read', code: 'EDATA' })
  const zone = process.env.TZ
  delete process.env.TZ
  try {
    t.throws(() => callSync('unknown', {}), { code: 'EAPIMETHOD' })
    await t.rejects(call('unknown', {}), { code: 'EAPIMETHOD' })
    const input = [true, true, []]
    t.equal(callSync('fund.isValidFunding', input), true)
    t.equal(await call('fund.isValidFunding', input), true)
  } finally {
    if (zone !== undefined) {
      process.env.TZ = zone
    }
  }
  const big = 'x'.repeat(64 * 1024 * 1024)
  t.throws(() => callSync('unknown', big), { code: 'EAPISIZE' })
})

t.test('failed subprocess and streams', async t => {
  // Only this test process uses the failing child handles.
  const sync = cp.spawnSync
  const async = cp.execFile
  const file = require.resolve(path)
  const initial = require.cache[file]
  let reply
  try {
    delete require.cache[file]
    cp.spawnSync = () => reply
    cp.execFile = (name, argv, opts, done) => {
      const stdin = new EventEmitter()
      stdin.end = () => {
        if (reply.write) {
          stdin.emit('error', reply.write)
        }
        done(reply.error, reply.stdout, reply.stderr)
      }
      return { stdin }
    }
    const bridge = require(file)
    const absent = Object.assign(new Error('missing'), { code: 'ENOENT' })
    for (const [r, code] of [
      [{ error: absent }, 'ENOENT'],
      [{ status: 1, error: undefined, stderr: 'diagnostic' }, 'EAPIPROCESS'],
      [{ status: 0, stderr: 'diagnostic' }, 'EAPIPROCESS'],
      [{ status: 0, stderr: '', stdout: Buffer.from([0xff]) }, 'EAPIPROTOCOL'],
    ]) {
      reply = r
      t.throws(() => bridge.callSync('read', null), { code })
      await t.rejects(bridge.call('read', null), { code })
    }
    reply = { error: Object.assign(new Error('exit 2'), { code: 2 }) }
    await t.rejects(bridge.call('read', null), { code: 'EAPIPROCESS' })
    reply = { write: Object.assign(new Error('pipe'), { code: 'EPIPE' }) }
    await t.rejects(bridge.call('read', null), { code: 'EPIPE' })
  } finally {
    require.cache[file] = initial
    cp.spawnSync = sync
    cp.execFile = async
  }
})

t.test('async bridge scopes are nested and isolated', async t => {
  const id = (tag, args) => Promise.resolve([tag, args])
  const input = { key: 'data' }
  await scoped.run(id, async () => {
    t.strictSame(await call('local', input), ['local', input])
    await scoped.run(async () => 42, async () => t.equal(await call('inner'), 42))
    t.strictSame(await call('outer', input), ['outer', input])
  })
  t.equal(scoped.getStore(), undefined)
})
