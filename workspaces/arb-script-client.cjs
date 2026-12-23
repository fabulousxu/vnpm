'use strict'

// Some consumers reload script metadata modules with isolated module
// caches. Keep one pure channel per installation and JS realm. Loading a
// second copy must not multiply process listeners or retain old metadata.
const key = Symbol.for('vnpm.arborist.scripts:' + __filename)
if (!Object.hasOwn(globalThis, key)) {
  const { call, close } = require('./arb-client.cjs')
  Object.defineProperty(globalThis, key, { value: Object.freeze({ call, close }), configurable: true })
}
module.exports = globalThis[key]
