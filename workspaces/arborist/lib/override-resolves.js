'use strict'

const { call } = require('../../arb-client.cjs')
const { keep } = call('arb.lockMeta', null)

function overrideResolves (resolved, opts) {
  const { omitLockfileRegistryResolved = false } = opts
  return keep[+!!omitLockfileRegistryResolved] ? resolved : undefined
}

module.exports = { overrideResolves }
