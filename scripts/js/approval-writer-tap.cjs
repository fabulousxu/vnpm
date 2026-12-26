'use strict'

// Capture calls made by the unmodified reference TAP test. Return each
// original result to TAP and leave its assertions and comparisons intact.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const Module = require('node:module')
const path = require('node:path')

const test = path.resolve('test/lib/utils/allow-scripts-writer.js')
const writer = '../../../lib/utils/allow-scripts-writer.js'
const allowed = '../../../workspaces/arborist/lib/script-allowed.js'
const log = process.env.VNPM_APPROVAL_TRACE
assert.equal(process.argv[1], test)
assert.ok(path.isAbsolute(log))

const serialize = (_, value) => value instanceof Set ? [...value] : value
const observe = (method, fn) => new Proxy(fn, {
  apply (target, thisArg, args) {
    const frame = new Error().stack.split('\n').find(line => line.includes(test + ':'))
    const line = Number(frame?.match(/:(\d+):\d+\)?$/)?.[1])
    assert.ok(line > 0, 'missing writer call site')
    const before = JSON.stringify(args, serialize)
    const result = Reflect.apply(target, thisArg, args)
    assert.equal(JSON.stringify(args, serialize), before, 'writer changed an input')
    assert.notEqual(result, undefined, 'unexpected writer result')
    fs.appendFileSync(log, JSON.stringify({ line, method, args, result }, serialize) + '\n')
    return result
  },
})

const load = Module._load
const imports = []
Module._load = function (id, parent, ...rest) {
  const mod = load.call(this, id, parent, ...rest)
  if (parent?.filename !== test || (id !== writer && id !== allowed)) {
    return mod
  }
  imports.push(id)
  if (id === allowed) {
    return observe('isScriptAllowed', mod)
  }
  return Object.fromEntries(Object.entries(mod).map(([key, fn]) => [key, observe(key, fn)]))
}
process.on('exit', () => assert.deepStrictEqual(imports, [allowed, writer]))
