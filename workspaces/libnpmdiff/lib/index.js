'use strict'

const { manifest } = require('../../diff-fetch.cjs')
const { capacity, send } = require('../../binary.cjs')
const { problem } = require('../../bridge.cjs')
const options = require('../../diff-options.cjs')
const tarball = require('./tarball.js')

module.exports = async function diff (specs, opts = {}) {
  if (specs.length !== 2) {
    const error = new TypeError('libnpmdiff needs two arguments to compare')
    error.code = 'EDIFFARGS'
    throw error
  }
  // Both lookups must finish before either package gets prepared.
  const [a, b] = await Promise.all(specs.map(spec => manifest(spec, opts)))
  const before = a.version
  const after = b.version
  const [left, right] = await Promise.all([tarball(a, opts), tarball(b, opts)])
  if (left.length + right.length > capacity) {
    throw problem('EAPISIZE', 'vnpm API frame too large')
  }
  const args = [options(opts), opts.diffFiles || [],
    [String(before), String(left.length)], [String(after), String(right.length)]]
  const { metadata } = await send('diff.compare', args, Buffer.concat([left, right]))
  return metadata
}
