'use strict'

// This observer runs unchanged against both libraries in temporary repositories.
const { readFileSync } = require('node:fs')
const assert = require('node:assert/strict')
const [source, preloaded, task, requested, ...args] = process.argv.slice(2)
const version = require(source)
assert.equal(task, 'version')
const opts = {}
if (preloaded === 'yes') {
  opts.pkg = JSON.parse(readFileSync('package.json'))
  opts.pkg._id = 'demo@1.0.0'
  opts.path = process.cwd()
  opts.cwd = '/wrong'
  opts.scriptShell = '/bin/sh'
}
while (args.length) {
  const input = args.shift()
  if (input === '-m') {
    opts.message = args.shift()
  } else if (input === '--preid') {
    opts.preid = args.shift()
  } else if (input.startsWith('--tag-version-prefix=')) {
    opts.tagVersionPrefix = input.slice(input.indexOf('=') + 1)
  } else {
    const on = !input.startsWith('--no-')
    const key = input.slice(on ? 2 : 5).replace(/-([a-z])/g, (_, c) => c.toUpperCase())
    assert(['ignoreScripts', 'gitTagVersion', 'allowSameVersion', 'force', 'json', 'commitHooks'].includes(key))
    opts[key] = on
  }
}
const events = []
for (const type of ['log', 'input']) {
  process.on(type, (...params) => events.push([type, ...params, opts.pkg?.version]))
}
const report = result => {
  console.log(JSON.stringify({ result, events, pkg: opts.pkg, id: Object.hasOwn(opts.pkg || {}, '_id') }))
}
version(requested, opts).then(v => report({ v }), error => {
  report({ type: error.constructor.name, name: error.name, message: error.message, ...error })
  process.exitCode = 1
})
