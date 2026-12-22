'use strict'

const { manifest } = require('./diff-fetch.cjs')

// The discovery pass supplies a local path, later requests are already
// parsed. Keep the original base directory without trusting derived fields.
module.exports = (spec, opts) => manifest(typeof spec === 'string'
  ? spec
  : { raw: spec.context[3], where: spec.context[2] }, opts)
