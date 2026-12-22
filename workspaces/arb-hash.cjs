'use strict'

const { spawnSync } = require('node:child_process')
const { binary, options, request, problem } = require('./bridge.cjs')
const { header, decode } = require('./frame.cjs')

const hashFile = (format, bytes) => {
  const text = Buffer.from(`${format}`).toString()
  const fields = request('arb.hashFile', text)
  // Use Buffer.concat's own input type checks, including the list index
  // in TypeError diagnostics. Keep the bytes out of JSON and argv.
  const body = Buffer.concat([Buffer.alloc(0), bytes])
  const input = Buffer.concat([header(fields.length, body.length), fields, body])
  const child = spawnSync(binary, ['--binary'], { ...options(), input })
  if (child.error) {
    throw child.error
  }
  if (child.status !== 0 || child.stderr.length) {
    throw problem('EAPIPROCESS', 'vnpm binary operation failed')
  }
  const reply = decode(child.stdout)
  if (reply.body.length || typeof reply.metadata !== 'string') {
    throw problem('EAPIPROTOCOL', 'Invalid extension digest response')
  }
  return reply.metadata
}

module.exports = { hashFile }
