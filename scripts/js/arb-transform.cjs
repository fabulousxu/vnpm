'use strict'

const assert = require('node:assert/strict')
const { writeFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { run } = require('./arb-live.cjs')
const api = require('../../workspaces/arb-transform.cjs')
const { callSync } = require('../../workspaces/bridge.cjs')

const tests = async (compare, protect, contrast, Original) => {
  const root = process.cwd()
  const fields = ['dependencies', 'optionalDependencies', 'peerDependencies', 'peerDependenciesMeta']
  writeFileSync(resolve(root, '.npm-extension.cjs'),
    'exports.transformManifest = function (...args) { return globalThis.cb.apply(this, args) }')
  const original = new Original({ root })
  await original.load()
  assert.equal(api.EXTENSION_POINT, Original.EXTENSION_POINT)
  const stat = {}
  const test = async (fn, patch = {}) => {
    const result = await compare((lib, events) => {
      const pkg = { name: '@a/b', version: '1.0.0', other: { a: 1, b: 2 }, ...patch }
      const instance = lib === Original ? original : { root }
      const callback = function (copy, context) {
        assert.notEqual(copy, pkg)
        assert.notEqual(copy.other, pkg.other)
        assert.equal(this, instance)
        events.push(Object.keys(context), context.root, context.extensionPoint, context.log('entered'))
        return fn(copy, context)
      }
      try {
        if (lib === Original) {
          globalThis.cb = callback
          const result = original.apply(pkg, { memoize: false })
          assert.ok(result)
          return result.pkg
        }
        return lib.isolate({ pkg: lib.transform(instance, callback, pkg), applied: null }).pkg
      } finally {
        delete globalThis.cb
        assert.deepEqual(pkg.other, { a: 1, b: 2 })
      }
    })
    const code = result.state.error?.properties[1][0]?.[3][1] ?? 'ok'
    stat[code] = (stat[code] ?? 0) + 1
  }
  for (const value of [null, undefined, true, false, 0, '', 1, 5n, 'x', [], [1], () => 1,
    Symbol('other'), { then () {} }, Promise.resolve({})]) {
    await test(() => value)
  }
  for (const error of [new Error('message'), new Error(''), { message: 42 }, 'whoops']) {
    for (const patch of [{}, { name: 'n', version: undefined }, { name: 'x', version: null }]) {
      await test((p, context) => { context.log(p.name); throw error }, patch)
    }
  }
  await test(() => ({}), { bad: () => {} })
  const values = [null, undefined, false, 2, true, '1.0.0', '', [], {}, { optional: true },
    new Date(0), Object.create(null), [1], 99n, NaN, Symbol('x')]
  for (const field of fields) {
    const always = field === 'dependencies' ? 'peerDependencies' : 'dependencies'
    for (const value of values) {
      if (typeof value !== 'symbol' && typeof value !== 'bigint') {
        await test(() => ({ [field]: value, [always]: { kept: 'ok' } }))
      }
      for (const k of ['x', 'a.b', '2', '⚡', '__proto__']) {
        await test(() => ({ [field]: { [k]: value }, [always]: { kept: 'ok' } }))
      }
    }
  }
  for (const key of ['version', 'scripts', 'name', 'dependenciesMeta', 'engines', 'other', 'file.name', '']) {
    for (const value of [{ c: true }, false, Symbol('x'), 1, [], null]) {
      await test(() => ({ dependencies: null, [key]: value, private: true }))
    }
  }
  await test(pkg => ({ ...pkg, other: { b: 2, a: 1 }, peerDependencies: { a: '^2' } }))
  await test(pkg => { pkg.other.a++; return pkg })
  await test(pkg => ({ ...pkg, peerDependencies: { a: '2' } }), { date: new Date(0) })
  await test(() => ({ dependencies: { a: '' }, newKey: undefined }))
  for (const code of ['ok', 'ENPMEXTENSIONTHROW', 'ENPMEXTENSIONRETURN', 'ENPMEXTENSIONFIELD', 'ENPMEXTENSIONVALUE']) {
    assert.ok(stat[code] > 1, code)
  }
  for (const data of [null, [], ['exception', 'p', '1'], ['check', 'p', '1', [], null],
    ['check', 'p', '1', [null], {}], ['check', 'p', '1', [], { bin: {} }]]) {
    const result = await protect(() => callSync('arb.transform', data))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-transform', 'npm-extension', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
