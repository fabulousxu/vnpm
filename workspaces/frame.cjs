'use strict'

const { maxBuffer, problem, response } = require('./bridge.cjs')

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

module.exports = { capacity, invalid, header, decode }
