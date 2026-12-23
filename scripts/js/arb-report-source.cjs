'use strict'

const { createRequire } = require('node:module')
const { old } = require('./arb-live.cjs')

// Resolve the reference from the exported fixture. Individual test
// processes bind their own in-memory reply and restore the module cache.
module.exports = transport => {
  const module = old.resolve('@npmcli/arborist/lib/audit-report.js')
  const require = createRequire(module)
  const path = require.resolve('npm-registry-fetch')
  require(path)
  const prior = require.cache[path].exports
  const saved = require.cache[module]
  try {
    delete require.cache[module]
    // Override calls only. Package document consumers still use the
    // reference transport's helper properties, including pickRegistry.
    require.cache[path].exports = new Proxy(prior, {
      apply: (fn, self, args) => Reflect.apply(transport, self, args),
    })
    return require(module)
  } finally {
    require.cache[path].exports = prior
    if (saved) {
      require.cache[module] = saved
    } else {
      delete require.cache[module]
    }
  }
}
