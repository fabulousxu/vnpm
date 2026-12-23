'use strict'

const t = require('tap')
const { Readable } = require('node:stream')
const { EventEmitter } = require('node:events')
const inject = require('./fixtures/vnpm-inject.cjs')
const { reader, session, exchange } = require('../vnpm-adapter/workspaces/channel.cjs')
const { open } = require('../vnpm-adapter/workspaces/calls.cjs')
const { request } = require('../vnpm-adapter/workspaces/bridge.cjs')
const { header } = require('../vnpm-adapter/workspaces/binary.cjs')
const invalid = { code: 'EAPIPROTOCOL' }
const processFailure = { code: 'EAPIPROCESS' }
const frame = data => {
  const body = Buffer.from(JSON.stringify(['vnpm/1', true, data]))
  return Buffer.concat([header(body.length, 0), body])
}
const stream = (rows, collect = []) => {
  const input = Readable.from(rows)
  input.write = (chunk, cb) => {
    collect.push(chunk)
    cb()
  }
  return input
}
const fake = (rows, status, signal, notify) => () => {
  const proc = new EventEmitter()
  const io = stream(rows)
  proc.stdio = [null, null, null, io]
  proc.stdout = new EventEmitter()
  proc.stderr = new EventEmitter()
  io.on('close', () => proc.emit('close', status, signal))
  if (notify) {
    process.nextTick(() => notify(proc, io))
  }
  return proc
}
const mock = (file, spawn) => inject(file, { 'node:child_process': { spawn } })

t.test('channel refuses truncated, oversized or trailing frames', async t => {
  const big = Buffer.alloc(8)
  big.writeUInt32BE(0xffffffff)
  for (const value of [big, header(1, 1), frame(42), Buffer.alloc(5)]) {
    await t.rejects(reader(stream([value])).next(), invalid)
  }
  for (const parts of [[frame([]), frame([])], [Buffer.concat([frame([]), frame([])])]]) {
    const input = reader(stream(parts))
    t.same(await input.next(), [])
    await t.rejects(input.end(), invalid)
  }
  for (const row of [['get'], ['get', '3', 'url', null, {}], ['stop', '0', 'url', null, {}]]) {
    await t.rejects(exchange(stream([frame(row)]), 'exec.ideal', {}, t.fail), invalid)
  }
  for (const code of ['EIO', undefined]) {
    const err = Object.assign(new Error('failed'), { code })
    const writes = []
    const input = stream([frame(['get', '0', 'uri', null, {}]), frame(['done', 17])], writes)
    t.equal(await exchange(input, 'exec.ideal', {}, async () => { throw err }), 17)
    t.same(writes[3], request('failure', ['0', code || 'FETCH_ERROR', 'failed']))
  }
  await t.rejects(session('unknown', null, t.fail), { code: 'EAPIMETHOD' })
})

t.test('interactive sessions reject bad results, signals and unexpected exits', async t => {
  const good = [frame(['done', 7])]
  for (const [status, signal] of [[9, null], [0, 'SIGTERM']]) {
    const job = mock('channel.cjs', fake(good, status, signal))
    await t.rejects(job.session('exec.ideal', [], t.fail), processFailure)
  }
  const broken = Object.assign(new Error('socket refused'), { code: 'EIO' })
  for (const notify of [p => p.emit('error', broken), (_, io) => io.emit('error', broken)]) {
    const job = mock('channel.cjs', fake(good, 0, null, notify))
    await t.rejects(job.session('exec.ideal', [], t.fail), { code: 'EIO' })
  }
})

t.test('only application errors allow continuing a call sequence', async t => {
  const real = open()
  await t.rejects(real.call('bad', {}), { code: 'EAPIMETHOD' })
  t.same(await real.call('exec.lockStart', null), [100, 1000])
  await real.close()
  await t.rejects(real.call('late', null), processFailure)
  for (const bad of [['1', []], ['0']]) {
    const client = mock('calls.cjs', fake([frame(bad)], 0, null)).open()
    await t.rejects(client.call('first', null), invalid)
    await t.rejects(client.call('next', null), invalid)
    await t.rejects(client.close(), invalid)
  }
  const ok = [frame(['0'])]
  for (const [status, signal] of [[3, null], [0, 'SIGINT']]) {
    await t.rejects(mock('calls.cjs', fake(ok, status, signal)).open().close(), processFailure)
  }
  for (const which of ['stdout', 'stderr']) {
    const notify = p => p[which].emit('data', Buffer.from('unexpected'))
    await t.rejects(mock('calls.cjs', fake(ok, 0, null, notify)).open().close(), processFailure)
  }
})

t.test('preserve the exact write error', async t => {
  const problem = Object.assign(new Error('pipe closed'), { code: 'EPIPE' })
  const socket = stream([])
  socket.write = (_, cb) => cb(problem)
  await t.rejects(exchange(socket, 'exec.ideal', [], t.fail), problem)
})

t.test('blocking API worker preserves application frames and reports shutdown failures', async t => {
  const sent = []
  const port = {
    on: (event, fn) => { port.read = fn },
    postMessage: msg => sent.push(msg),
    close: () => { port.closed = true },
  }
  let failure
  let closing
  inject('arb-worker.cjs', {
    'node:worker_threads': { workerData: { port, mode: true } },
    'calls.cjs': { open: pure => {
      t.equal(pure, true)
      return {
        frame: async (method, arg) => {
          if (failure) {
            throw failure
          }
          return [method, arg]
        },
        close: async () => {
          if (closing) {
            throw closing
          }
        },
      }
    } },
  })
  const read = async bytes => {
    const latch = new Int32Array(new SharedArrayBuffer(4))
    port.closed = false
    await port.read([latch, bytes])
    t.equal(Atomics.load(latch, 0), 1)
    return sent.shift()
  }
  const bytes = request('arb.paths', 'arg')
  t.strictSame(await read(bytes), { frame: ['arb.paths', 'arg'] })
  t.equal(port.closed, false)
  t.strictSame(await read(null), { closed: true })
  t.equal(port.closed, true)
  failure = Object.assign(new Error('failed'), { code: 'EPIPE' })
  t.strictSame(await read(bytes), { failure: { message: 'failed', code: 'EPIPE' } })
  t.equal(port.closed, true)
  closing = Object.assign(new Error('stopped'), { code: 'EIO' })
  t.strictSame(await read(bytes), { failure: { message: 'failed (close: stopped)', code: 'EPIPE' } })
  t.strictSame(await read(null), { failure: { message: 'stopped', code: 'EIO' } })
  t.equal(port.closed, true)
})

t.test('limited socket carries only pure Arborist requests', async t => {
  const pure = open(true)
  try {
    await t.rejects(pure.call('exec.lockStart', null), { code: 'EAPIMETHOD' })
    await t.rejects(pure.call('arb.retire', null), { code: 'EAPIMETHOD' })
    t.equal(await pure.call('arb.paths', ['relative', '/x', '/x/y']), 'y')
    t.strictSame(await pure.frame('arb.paths', ['portable', 'a']), ['vnpm/1', true, 'a'])
  } finally {
    await pure.close()
  }
})

t.test('completed exchanges preserve frame boundaries and binary bytes', async t => {
  const writes = []
  const channel = stream([frame(['get', '0', 'url', '@scope', { key: 'value' }]), frame(['done', 9])], writes)
  const body = Buffer.from([0, 1, 255])
  const result = await exchange(channel, 'exec.ideal', [], async (...input) => {
    t.strictSame(input, ['url', '@scope', { key: 'value' }])
    return { address: 'url', status: 200, reason: 'OK', headers: [], body }
  })
  t.equal(result, 9)
  const data = request('http', ['0', 'url', '200', 'OK', []])
  t.strictSame(writes.slice(2), [header(data.length, body.length), data, body])
  const job = mock('channel.cjs', fake([frame(['done', 31])], 0, null))
  t.equal(await job.session('exec.ideal', [], t.fail), 31)
})

t.test('scoped calls release the channel on success and failure', async t => {
  const { invoke } = require('../vnpm-adapter/workspaces/calls.cjs')
  const { call, scoped } = require('../vnpm-adapter/workspaces/bridge.cjs')
  t.equal(await invoke(() => call('arb.paths', ['relative', '/a', '/a/b'])), 'b')
  t.equal(scoped.getStore(), undefined)
  await t.rejects(invoke(() => call('arb.paths', {})), invalid)
  t.equal(scoped.getStore(), undefined)
})
