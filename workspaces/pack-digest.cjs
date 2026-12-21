'use strict'

const { send } = require('./binary.cjs')
const { sri } = require('./provider.cjs')

// Lean decides whether the bytes match. Only reconstruct the JS class
// instances needed by callers who inspect an integrity failure.
const failure = error => {
  if (error.code === 'EINTEGRITY' && error.algorithm) {
    error.found = sri.parse(error.found)
    error.sri = sri.parse(error.sri)
    error.expected = error.sri[error.algorithm]
  } else if (error.code === 'EBADSIZE') {
    error.expected = Number(error.expected)
    error.sri = error.sri && sri.parse(error.sri)
  }
  return error
}

const measurements = (claim, opts = {}) => {
  const size = typeof opts.size === 'number' ? String(opts.size) : null
  const algorithms = opts.algorithms || ['sha512']
  return [claim == null ? null : String(claim), algorithms, size]
}

const verify = async (bytes, claim, opts) => {
  const data = measurements(claim, opts)
  try {
    return await send('pack.verify', data, bytes)
  } catch (error) {
    throw failure(error)
  }
}

module.exports = { verify, measurements }
