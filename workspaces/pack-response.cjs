'use strict'

const { problem } = require('./bridge.cjs')

const cutoff = opts => {
  // Building the default child options serializes the cutoff immediately,
  // before any registry or cache access.
  if (opts.before && !opts.npmCliConfig) {
    if (typeof opts.before.toISOString !== 'function') {
      throw new TypeError('this.before.toISOString is not a function')
    }
    return opts.before.toISOString()
  }
  return ''
}

const collect = async (stream, limit) => {
  let length = 0
  const parts = []
  for await (const chunk of stream) {
    length += chunk.length
    if (length > limit) {
      stream.destroy()
      throw problem('EAPISIZE', 'Package archive exceeds size limit')
    }
    parts.push(chunk)
  }
  return Buffer.concat(parts, length)
}

module.exports = { cutoff, collect }
