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
