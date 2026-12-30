'use strict'

// Compare the pacote manifest read used by Arborist on a live SSH source.
const { old } = require('./arb-live.cjs')
const { createRequire } = require('node:module')
const { shape } = require('./api-live.cjs')
const ref = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))
const original = process.argv[3] === 'npm'
const npa = original ? ref('npm-package-arg') : require('../../workspaces/arb-spec.cjs')
const api = original ? ref('pacote') : require('../../workspaces/arb-ideal-fetch.cjs')
const spec = (original ? npa : npa.parse)(process.argv[4], process.cwd())
const logs = []
process.on('log', (...args) => logs.push(args))
const opts = {
  where: process.cwd(), cache: process.env.npm_config_cache,
  ignoreScripts: true, allowGit: 'all', retry: { retries: 0 },
}
api.manifest(spec, opts).then(pkg => {
  const symbols = Object.getOwnPropertySymbols(pkg).map(k => [Symbol.keyFor(k), pkg[k]])
  console.log(JSON.stringify(shape([pkg, symbols, logs, spec.fetchSpec])))
}).catch(err => {
  console.error(err)
  process.exitCode = 1
})
