'use strict'

// Applications may reload the config module with a fresh CommonJS cache.
// Share only the transport for this installation in the current realm.
// The worker closes on idle or exit. No configuration results are cached.
const key = Symbol.for('vnpm.config.client:' + __filename)
if (!Object.hasOwn(globalThis, key)) {
  const client = require('./arb-client.cjs').config
  Object.defineProperty(globalThis, key, { value: Object.freeze(client), configurable: true })
}
module.exports = globalThis[key]
