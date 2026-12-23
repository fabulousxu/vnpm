'use strict'

const { spawn } = require('node:child_process')
const { binary, options, request, unpack, scoped, problem } = require('./bridge.cjs')
const { reader, sendFrame } = require('./channel.cjs')

const invalid = () => problem('EAPIPROTOCOL', 'Invalid vnpm call sequence')
const failure = () => problem('EAPIPROCESS', 'vnpm call session failed')

const modes = new Map([[false, '--calls'], [true, '--arb-calls'], ['exec', '--exec-calls'], ['config', '--config-calls']])

const open = (pure = false) => {
  const proc = spawn(binary, [modes.get(pure)], { ...options(), stdio: ['ignore', 'pipe', 'pipe', 'pipe'] })
  const socket = proc.stdio[3]
  const input = reader(socket)
  let seq = 0n
  let done = false
  let error
  const fail = err => { error ||= err }
  const closed = new Promise(resolve => {
    proc.on('error', fail)
    proc.on('close', (status, signal) => {
      if (status || signal) {
        fail(failure())
      }
      resolve()
    })
    // Accidental writes to the standard streams are never treated as frames.
    proc.stdout.on('data', () => fail(failure()))
    proc.stderr.on('data', () => fail(failure()))
    socket.on('error', fail)
  })

  let tail = Promise.resolve()
  const enqueue = (message, id, length) => {
    const step = tail.then(async () => {
      if (error) {
        throw error
      }
      await sendFrame(socket, message)
      const row = await input.next()
      if (row[0] !== id || row.length !== length) {
        throw invalid()
      }
      return row[1]
    })
    // The next response may only be read after this frame. Protocol
    // failure poisons the queue, an application rejection does not.
    tail = step.then(() => {}, fail)
    return step
  }
  const frame = (method, args) => {
    if (done) {
      throw failure()
    }
    const id = String(seq)
    const message = request('call', [id, method, args])
    seq++
    return enqueue(message, id, 2)
  }
  return {
    frame,
    async call (method, args) {
      return unpack(await frame(method, args))
    },
    async close () {
      done = true
      const id = String(seq)
      try {
        await enqueue(request('close', id), id, 1)
        await input.end()
      } catch (err) {
        fail(err)
      } finally {
        socket.destroy()
        await closed
      }
      if (error) {
        throw error
      }
    },
  }
}

const invoke = async fn => {
  const client = open()
  try {
    return await scoped.run(client.call, fn)
  } finally {
    await client.close()
  }
}

module.exports = { open, invoke }
