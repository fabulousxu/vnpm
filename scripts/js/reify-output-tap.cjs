'use strict'

// Observe reifyOutput at the test import. The original function and TAP
// snapshot assertions still run. No lifecycle script in a mock is executed.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const Module = require('node:module')
const path = require('node:path')

const test = path.resolve('test/lib/utils/reify-output.js')
const trace = process.env.VNPM_REIFY_TRACE
assert.equal(process.argv[1], test)
assert.ok(path.isAbsolute(trace))

function observe (target, receiver, args) {
  const [npm, { actualTree, auditReport, diff }, extras] = args
  const { inventory, edgesOut } = actualTree
  const { fund, json, auditLevel } = npm.flatOptions
  const config = { fund, json, auditLevel, command: npm.command, global: npm.global,
    silent: npm.silent, long: npm.config.get('long'), dry: npm.config.get('dry-run') }
  const children = diff?.children.map(d => {
    assert.equal(d.children, undefined, 'only flat fixture diffs supported')
    if (d.action === 'ADD' && !npm.silent) {
      return { ...d, installed: inventory.has(d.ideal) }
    }
    return d
  })
  const dependencies = [...(edgesOut?.values() ?? [])].map(({ to }) => {
    assert.equal(to.edgesOut, undefined, 'only direct fixture funding supported')
    return to
  })
  const before = process.exitCode
  const output = []
  const logs = []
  const onOutput = (...values) => output.push(values)
  const onLog = (...values) => logs.push(values)
  const elapsed = []
  const now = Date.now
  process.prependListener('output', onOutput)
  process.prependListener('log', onLog)
  Date.now = () => {
    const time = now()
    elapsed.push(time - npm.started)
    return time
  }
  let result
  try {
    result = Reflect.apply(target, receiver, args)
  } finally {
    Date.now = now
    process.removeListener('log', onLog)
    process.removeListener('output', onOutput)
  }
  const input = { config, children, dependencies, inventory: inventory?.size,
    auditReport, extras, elapsed }
  const reference = { output, logs, before, after: process.exitCode }
  fs.appendFileSync(trace, JSON.stringify({ input, reference }) + '\n')
  return result
}

let imports = 0
const load = Module._load
Module._load = function (id, parent, ...rest) {
  const mod = load.call(this, id, parent, ...rest)
  if (parent?.filename !== test || id !== '../../../lib/utils/reify-output.js') {
    return mod
  }
  imports++
  return new Proxy(mod, { apply: observe })
}
process.on('exit', () => assert.equal(imports, 1))
