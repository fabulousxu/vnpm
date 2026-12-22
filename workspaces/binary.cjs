'use strict'

const { execFile } = require('node:child_process')
const { binary, maxBuffer, options, problem, request, response } = require('./bridge.cjs')

const capacity = 512 * 1024 * 1024
const invalid = () => problem('EAPIPROTOCOL', 'Invalid vnpm binary frame')
const header = (size, length) => {
  if (size > maxBuffer || length > capacity) {
    throw problem('EAPISIZE', 'vnpm API frame too large')
  }
  const out = Buffer.alloc(8)
  out.writeUInt32BE(size)
  out.writeUInt32BE(length, 4)
  return out
}

const decode = output => {
  if (output.length < 8) {
    throw invalid()
  }
  const size = output.readUInt32BE()
  const length = output.readUInt32BE(4)
  if (size > maxBuffer || length > capacity || output.length !== 8 + size + length) {
    throw invalid()
  }
  const metadata = response(output.subarray(8, 8 + size))
  return { metadata, body: output.subarray(8 + size) }
}

// Send the binary part without processing it through JSON, UTF-8, base64
// or argv. Use the body returned by Lean after validation, never an input
// buffer which might have been changed by the parent in the meantime.
const send = (method, fields, body = Buffer.alloc(0), workspace) => new Promise((resolve, reject) => {
  if (!Buffer.isBuffer(body)) {
    throw invalid()
  }
  const payload = request(method, fields)
  const prefix = header(payload.length, body.length)
  const opts = { ...options(), encoding: 'buffer', maxBuffer: capacity + maxBuffer + 8 }
  if (workspace !== undefined) {
    opts.cwd = workspace
    opts.env.TMPDIR = workspace
  }
  let writeError
  const child = execFile(binary, ['--binary'], opts, (err, stdout, stderr) => {
    if (err || writeError || stderr.length) {
      return reject(err || writeError || problem('EAPIPROCESS', 'vnpm binary operation failed'))
    }
    try {
      resolve(decode(stdout))
    } catch (error) {
      reject(error)
    }
  })
  child.stdin.on('error', error => { writeError = error })
  child.stdin.write(prefix)
  child.stdin.write(payload)
  child.stdin.end(body)
})

module.exports = { send, decode, header, capacity }
