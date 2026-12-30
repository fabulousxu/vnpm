'use strict'

// Exercise the public function, including the actual npx cache installation.
// The only executable available under this name is our synthetic package.
const { join } = require('node:path')
const { readFileSync } = require('node:fs')
const original = process.argv[3] === 'npm'
const exec = original ? require(join(process.argv[2], 'workspaces/libnpmexec')) : require('../../workspaces/libnpmexec')
const { spec, options, packages } = JSON.parse(readFileSync(0))
const path = process.cwd()
const args = ['first', '', 'two words', "a'b"]
const opts = {
  path, runPath: path, cache: join(process.env.npm_config_cache, '_cacache'),
  npxCache: join(path, 'npx'), registry: 'http://127.0.0.1:9/', audit: false,
  fetchRetries: 0, retry: { retries: 0 }, yes: true, allowGit: 'all', ignoreScripts: true,
  args: [packages ? 'exec-test' : spec, ...args], packages: packages ? [spec] : [], ...options,
}
const events = []
process.on('input', (...args) => events.push(args))
const report = result => console.log(JSON.stringify({ result, events, args: opts.args, packages: opts.packages }))
exec(opts).then(ok => report({ ok }), err => report({ code: err.code, message: err.message }))
