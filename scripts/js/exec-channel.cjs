'use strict'

const assert = require('node:assert/strict')
const { spawn, spawnSync } = require('node:child_process')
const { once } = require('node:events')
const { networkInterfaces } = require('node:os')
const { appendFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { Duplex, Readable } = require('node:stream')
const { setImmediate: tick } = require('node:timers/promises')
const { reader, exchange, session } = require('../../workspaces/channel.cjs')
const { binary, request, options, maxBuffer } = require('../../workspaces/bridge.cjs')
const { header, capacity } = require('../../workspaces/binary.cjs')
const prepare = require('../../workspaces/exec-cache.cjs')

const empty = Buffer.alloc(0)
const lengths = (n, m) => {
  const buffer = Buffer.alloc(8)
  buffer.writeUInt32BE(n)
  buffer.writeUInt32BE(m, 4)
  return buffer
}
const frame = (raw, body = empty) => Buffer.concat([header(raw.length, body.length), raw, body])
const value = data => frame(Buffer.from(JSON.stringify(['vnpm/1', true, data])))
const problem = 'EAPIPROTOCOL'
const trace = 'exec-channel.jsonl'
let protection = 0
const log = row => {
  appendFileSync(trace, JSON.stringify({ original: false, ...row }) + '\n')
  protection++
}

const check = async () => {
  assert.deepStrictEqual(Object.keys(networkInterfaces()), ['lo'])
  const detached = spawnSync(binary, ['--session'], { ...options(), stdio: ['ignore', 'pipe', 'pipe'] })
  assert.equal(detached.status, 1)
  assert.equal(detached.stdout.length, 0)
  assert.match(detached.stderr.toString(), /Expected a private API socket/)
  log({ detached: detached.stderr.toString() })

  const { key, path } = await prepare(resolve('npx'), ['p'])
  const base = 'https://registry.example/'
  const url = base + 'p'
  const input = [key, path, resolve('cache'), ['p@1.0.0'], { registry: base }]
  const start = frame(request('exec.ideal', input))
  const message = Buffer.from(JSON.stringify({ name: 'p', 'dist-tags': { latest: '1.0.0' },
    versions: { '1.0.0': { name: 'p', version: '1.0.0', dist: { tarball: url + '.tgz' } } } }))
  const row = ['0', url, '200', 'OK', [['cache-control', 'no-store']]]
  const response = frame(request('http', row), message)

  const inspect = async (first, second, code, split = false) => {
    const child = spawn(binary, ['--session'], { ...options(), stdio: ['ignore', 'pipe', 'pipe', 'pipe'] })
    const closed = once(child, 'close')
    const socket = child.stdio[3]
    const live = reader(socket)
    let ticket
    const write = async data => {
      if (split) {
        for (const byte of data) {
          socket.write(Buffer.from([byte]))
          await tick()
        }
      } else {
        socket.write(data)
      }
    }
    await write(first)
    if (second) {
      ticket = await live.next()
      assert.deepStrictEqual(ticket.slice(0, 4), ['get', '0', url, base])
      await write(second)
    }
    socket.end()
    let result
    if (code) {
      await assert.rejects(live.next(), err => {
        result = { code: err.code, message: err.message }
        return err.code === code
      })
    } else {
      result = await live.next()
      assert.equal(result[0], 'done')
      assert.equal(result[1].length, 2)
      assert.equal(result[1][1][1], 'p')
    }
    await live.end()
    assert.deepStrictEqual(await closed, [0, null])
    assert.equal(child.stdout.read(), null)
    assert.equal(child.stderr.read(), null)
    log({ first, second, ticket, result })
  }

  for (const first of [empty, Buffer.alloc(7), Buffer.alloc(8), lengths(1, 0),
    frame(Buffer.from([0xff])), frame(Buffer.from('[')), frame(Buffer.from('{}')), start.subarray(0, -1)]) {
    await inspect(first, null, problem)
  }
  for (const first of [lengths(maxBuffer + 1, 0), lengths(0, 1)]) {
    await inspect(first, null, 'EAPISIZE')
  }
  await inspect(frame(request('unknown', null)), null, 'EAPIMETHOD', true)
  await inspect(frame(request('exec.ideal', null)), null, problem)
  for (const second of [empty, response.subarray(0, -1), lengths(maxBuffer + 1, 0),
    lengths(1, capacity + 1), frame(request('failure', ['1', 'EFAIL', 'error'])),
    frame(request('http', ['0', url, '200', 'OK', [['Authorization', 'should-not-propagate']]]), message),
    frame(request('http', ['1', ...row.slice(1)]), message), frame(request('not-http', row), message)]) {
    await inspect(start, second, problem)
  }
  await inspect(start, response, null, true)
  await inspect(start, frame(request('http', row), Buffer.concat([message, Buffer.alloc(200000, 32)])))

  const done = value(['done', [true]])
  for (const parts of [[], [Buffer.alloc(7)], [lengths(maxBuffer + 1, 0)], [lengths(0, 1)],
    [value({})], [value(['bad'])], [done, done], [Buffer.concat([done, done])],
    [value(['get', '1', url, base, {}])]]) {
    const stream = new Duplex({
      read () {
        for (const part of parts) {
          this.push(part)
        }
        this.push(null)
      },
      write (chunk, enc, cb) { cb() },
    })
    await assert.rejects(exchange(stream, 'exec.ideal', input, () => assert.fail()), { code: problem })
    log({ parts })
  }
  const chunks = reader(Readable.from(Array.from(done, n => Buffer.from([n]))))
  assert.deepStrictEqual(await chunks.next(), ['done', [true]])
  await chunks.end()
  log({ done })
  await assert.rejects(session('exec.ideal', input, async () => {
    throw Object.assign(new Error('synthetic failure'), { code: 'ECANCELED' })
  }), { code: 'ECANCELED' })
  log({ failure: 'ECANCELED' })
  console.log(JSON.stringify({ direct: 0, protection }))
}
check().catch(error => { console.error(error); process.exitCode = 1 })
