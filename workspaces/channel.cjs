'use strict'

const { spawn } = require('node:child_process')
const { binary, options, maxBuffer, request, response, problem } = require('./bridge.cjs')
const { header } = require('./binary.cjs')

const invalid = () => problem('EAPIPROTOCOL', 'Invalid vnpm session frame')
const empty = Buffer.alloc(0)
const reader = stream => {
  const input = stream[Symbol.asyncIterator]()
  let chunk = empty
  const take = async length => {
    const bytes = Buffer.allocUnsafe(length)
    for (let pos = 0; pos < length;) {
      if (!chunk.length) {
        const next = await input.next()
        if (next.done) {
          throw invalid()
        }
        chunk = next.value
      }
      const n = chunk.copy(bytes, pos, 0, length - pos)
      pos += n
      chunk = chunk.subarray(n)
    }
    return bytes
  }
  return {
    async next () {
      const sizes = await take(8)
      const length = sizes.readUInt32BE()
      if (length > maxBuffer || sizes.readUInt32BE(4) !== 0) {
        throw invalid()
      }
      const data = response(await take(length))
      if (!Array.isArray(data)) {
        throw invalid()
      }
      return data
    },
    async end () {
      if (chunk.length || !(await input.next()).done) {
        throw invalid()
      }
    },
  }
}

const write = (stream, bytes) => new Promise((resolve, reject) => {
  stream.write(bytes, error => error ? reject(error) : resolve())
})

const sendFrame = async (stream, payload, bytes = empty) => {
  await write(stream, header(payload.length, bytes.length))
  await write(stream, payload)
  if (bytes.length) {
    await write(stream, bytes)
  }
}

const send = async (stream, method, args, bytes) =>
  sendFrame(stream, request(method, args), bytes)

const exchange = async (socket, method, args, read) => {
  const input = reader(socket)
  await send(socket, method, args)
  for (let seq = 0n; ; seq++) {
    const row = await input.next()
    if (row.length === 2 && row[0] === 'done') {
      await input.end()
      return row[1]
    }
    if (row.length !== 5 || row[0] !== 'get' || row[1] !== String(seq)) {
      throw invalid()
    }
    const [, id, url, scope, fields] = row
    let value
    try {
      value = await read(url, scope, fields)
    } catch (err) {
      await send(socket, 'failure', [id, String(err.code || 'FETCH_ERROR'), err.message])
      continue
    }
    const { address, status, reason, headers, body } = value
    await send(socket, 'http', [id, address, String(status), reason, headers], body)
  }
}

// The socket is fd 3. Neither a lifecycle script nor any diagnostic can
// write a control frame by printing to the inherited output streams.
const session = async (method, args, read) => {
  const proc = spawn(binary, ['--session'], { ...options(), stdio: ['ignore', 'inherit', 'inherit', 'pipe'] })
  const socket = proc.stdio[3]
  let failure
  const closed = new Promise(resolve => {
    proc.on('error', err => { failure = err })
    proc.on('close', (status, signal) => {
      if (status !== 0 || signal) {
        failure ||= problem('EAPIPROCESS', 'vnpm session terminated unexpectedly')
      }
      resolve()
    })
  })
  let result
  try {
    socket.on('error', err => { failure ||= err })
    result = await exchange(socket, method, args, read)
  } catch (err) {
    failure ||= err
  } finally {
    socket.destroy()
    await closed
  }
  if (failure) {
    throw failure
  }
  return result
}

module.exports = { session, exchange, reader, send, sendFrame }
