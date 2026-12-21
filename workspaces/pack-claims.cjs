'use strict'

const { call } = require('./bridge.cjs')
const { send } = require('./binary.cjs')

// Snapshot primitive claim values before any asynchronous I/O. The registry
// document may live in a caller-supplied mutable cache.
const merge = async (dist, opts) => {
  const expected = opts.integrity == null ? null : String(opts.integrity)
  const strict = opts.dryRun === false || !!(opts.cache || opts.verifySignatures || opts.verifyAttestations)
  const source = { integrity: dist?.integrity, shasum: dist?.shasum }
  const input = [expected, source, strict]
  return { claim: await call('pack.merge', input), input }
}

const seal = (input, bytes) => send('pack.seal', input, bytes)

module.exports = { merge, seal }
