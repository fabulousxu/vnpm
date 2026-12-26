'use strict'

// Observe only direct imports from the original test. The JS functions,
// snapshot assertions and report equality checks run normally.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const Module = require('node:module')
const path = require('node:path')
const test = process.argv[1]
const file = path.basename(test)
const trace = process.env.VNPM_EXPLAIN_TRACE
assert.ok(['explain-dep.js', 'explain-eresolve.js'].includes(file))
assert.equal(test, path.resolve('test/lib/utils', file))
assert.ok(path.isAbsolute(trace))

// JSON cannot express a true cycle. Include three occurrences of each
// object on a path, so failing to stop at a repeated origin changes the
// text. Siblings get independent paths. Ignore the fixture's toJSON hook
// which otherwise erases the entire explanation.
const project = (value, ancestors = []) => {
  if (!value || typeof value !== 'object') {
    return value
  }
  if (ancestors.filter(x => x === value).length === 3) {
    return null
  }
  const next = [...ancestors, value]
  if (Array.isArray(value)) {
    return value.map(item => project(item, next))
  }
  return Object.fromEntries(Object.entries(value)
    .filter(([k, v]) => k !== 'toJSON' || typeof v !== 'function')
    .map(([k, v]) => [k, project(v, next)]))
}

function input (method, args) {
  const [value, second, third] = args
  const node = method === 'explainNode' || method === 'explainEdge'
  const level = (node ? third : second).level
  assert.ok(level === 0 || level === 3)
  assert.equal(args.length, method === 'printNode' ? 2 : 3)
  if (method === 'report') {
    assert.equal(third.level, 0)
  }
  const depth = node ? second : method === 'explain' ? third : undefined
  return { method, color: level === 3, depth: String(depth), value: project(value) }
}

let imports = 0
const load = Module._load
Module._load = function (id, parent, ...rest) {
  const mod = load.call(this, id, parent, ...rest)
  if (parent?.filename !== test || id !== '../../../lib/utils/' + file) {
    return mod
  }
  imports++
  return Object.fromEntries(Object.entries(mod).map(([method, fn]) => [method, (...args) => {
    const data = input(method, args)
    const result = fn(...args)
    assert.deepStrictEqual(input(method, args), data)
    fs.appendFileSync(trace, JSON.stringify({ data, result }) + '\n')
    return result
  }]))
}
process.on('exit', () => assert.equal(imports, 1))
