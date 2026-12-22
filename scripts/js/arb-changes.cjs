'use strict'

const assert = require('node:assert/strict')
const { writeFileSync } = require('node:fs')
const { run } = require('./arb-live.cjs')
const api = require('../../workspaces/arborist/lib/npm-extension.js')
const { callSync } = require('../../workspaces/bridge.cjs')
const controls = new WeakMap()

const tests = async (compare, protect, contrast, Original) => {
  const root = process.cwd()
  writeFileSync('.npm-extension.cjs',
    'exports.transformManifest = function (pkg, ctx) { return globalThis.handlers.get(this)(pkg, ctx) }')
  globalThis.handlers = controls
  const original = new Original({ root })
  const candidate = new api({ root })
  await original.load()
  await candidate.load()
  const fields = ['dependencies', 'optionalDependencies', 'peerDependencies', 'peerDependenciesMeta']
  const withInstance = (lib, callback) => {
    const instance = lib === Original ? original : candidate
    controls.set(instance, callback)
    return instance
  }
  const base = { name: 'a', version: '2.0.0', other: { deep: [1, 2] } }
  await compare(lib => {
    const instance = new lib({ root })
    assert.equal(instance.apply(base), null)
    assert.equal(lib.NpmExtension, lib)
    return [Object.keys(lib), instance, lib.hasExtensionFile(root),
      Object.getOwnPropertyNames(lib.prototype), lib.EXTENSION_POINT]
  })
  for (const missing of [null, undefined, {}, { name: 0 }, { name: false }, { name: '' }]) {
    await compare(lib => withInstance(lib, () => assert.fail('nameless callback')).apply(missing))
  }
  const keys = ['a', '😀', '\ue000', 'x', '12', '2', '10', 'é', 'e\u0301', 'constructor', 'toString',
    '__proto__', 'x.y', '']
  for (const field of fields) {
    for (let i = 0; i < keys.length; i++) {
      for (const start of [0, 2, 4]) {
        const names = keys.slice(i).concat(keys.slice(0, i))
        const value = (k, n) => field === 'peerDependenciesMeta'
          ? { [k]: { optional: n % 2 === 0 }, q: n }
          : String(n)
        const before = Object.fromEntries(names.slice(start, start + 6).map((k, n) => [k, value(k, n)]))
        const after = Object.fromEntries(names.slice(2, 9).map((k, n) => [k, value(k, n)]))
        const result = await compare(lib => {
          const pkg = structuredClone({ ...base, [field]: before })
          const instance = withInstance(lib, (copy, context) => {
            copy[field] = after
            context.log(field)
            return copy
          })
          const change = instance.apply(pkg, { memoize: false })
          assert.ok(change)
          assert.equal(change.applied.extensionPoint, 'transformManifest')
          assert.deepEqual(change.applied[field], [...change.applied[field]].sort())
          assert.notEqual(change.pkg.other, pkg.other)
          assert.deepEqual(pkg[field], before)
          return change
        })
        assert.equal(result.state.error, undefined)
      }
    }
  }
  for (const [before, after] of [
    [{ a: 0 }, { a: -0 }], [{ a: NaN }, { a: NaN }], [{ x: undefined }, {}],
    [{ a: {} }, { a: [] }], [{ b: 1, a: 2 }, { a: 2, b: 1 }],
    [{ d: new Date(1) }, { d: new Date(2) }], [{ n: [1,'2'] }, { n: [1,2] }],
  ]) {
    await compare(lib => withInstance(lib, () => ({ peerDependenciesMeta: { p: after } }))
      .apply({ ...base, peerDependenciesMeta: { p: before } }, { memoize: false }))
  }
  for (let i = 0; i < 36; i++) {
    const result = await compare((lib, events) => {
      let n = 0
      const extension = withInstance(lib, pkg => {
        events.push([++n, pkg.name])
        return i % 3 === 1 ? {} : { dependencies: { y: String(n) } }
      })
      const item = { ...base, name: 'package-' + i, _resolved: 'file:/x' }
      if (i % 2) {
        item._integrity = 'sha512-' + i
      }
      const first = extension.apply(item, { memoize: false })
      const second = extension.apply(item)
      assert.equal(n, 2)
      const copy = structuredClone(second)
      if (second) {
        second.pkg.other.deep.push(10)
        second.applied.dependencies[0] = 'mutated'
      }
      const cached = extension.apply({ ...item, other: 'changed' }, { memoize: false })
      assert.deepEqual(cached, copy)
      assert.equal(n, 2)
      const update = extension.apply({ ...item, version: '9.0.0', _resolved: 'file:/y' })
      assert.equal(n, i % 2 ? 2 : 3)
      return [first, copy, second, cached, update]
    })
    assert.equal(result.state.error, undefined)
  }
  for (const fn of [
    () => ({ name: 'b' }), () => Promise.resolve(null), () => 1, () => ({ dependencies: { a: true } }),
    () => { throw new Error('error') }, () => ({ optionalDependencies: null }),
  ]) {
    await compare(lib => {
      const instance = withInstance(lib, fn)
      const errors = []
      for (let n = 0; n < 2; n++) {
        try {
          instance.apply(base)
          assert.fail('invalid transform was cached')
        } catch (error) {
          assert.ok(error.code.startsWith('ENPMEXTENSION'))
          errors.push(error)
        }
      }
      return errors
    })
  }
  delete globalThis.handlers
  for (const data of [null, [], ['identity', null, 'a', '1'], ['changes', null],
    ['changes', { bin: {} }], ['changes', { dependencies: [] }],
    ['changes', { dependencies: { a: 1 } }]]) {
    const result = await protect(() => callSync('arb.changes', data))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-changes', 'npm-extension', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
