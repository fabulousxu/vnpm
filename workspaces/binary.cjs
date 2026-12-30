'use strict'

const { execFile } = require('node:child_process')
const { binary, maxBuffer, options, problem, request } = require('./bridge.cjs')

const { header, invalid, capacity, decode } = require('./frame.cjs')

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
  // Only network Git jobs can use the requesting process's SSH agent.
  // The Lean transport checks the source, policy and host before use.
  if ((method === 'pack.gitNetwork' || method === 'arb.gitManifest') && process.env.SSH_AUTH_SOCK) {
    opts.env.SSH_AUTH_SOCK = process.env.SSH_AUTH_SOCK
  }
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
