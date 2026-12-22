'use strict'

const assert = require('node:assert/strict')
const api = require('../../workspaces/arborist/lib/package-extensions.js')
const { callSync } = require('../../workspaces/bridge.cjs')
const { run } = require('./arb-live.cjs')

const freeze = data => {
  if (data && typeof data === 'object' && !Object.isFrozen(data)) {
    Object.freeze(data)
    Object.values(data).forEach(freeze)
  }
  return data
}
const tests = async (compare, protect, contrast) => {
  const [dep, opt, peer, meta] = api.EXTENSION_FIELDS
  const stat = {}
  const sample = async (raw, pkg) => {
    const result = await compare((lib, effects) => {
      const instance = new lib(freeze(raw))
      assert.equal(instance.raw, raw)
      assert.equal(lib.PackageExtensions, lib)
      effects.push(instance.present, instance.hash)
      const applied = instance.apply(freeze(pkg))
      if (applied) {
        const next = applied.pkg
        assert.notEqual(next, pkg)
        assert.equal(next.other, pkg.other)
        for (const field of lib.EXTENSION_FIELDS) {
          if (pkg[field] && typeof pkg[field] === 'object') {
            assert.notEqual(next[field], pkg[field])
          }
          if (next[field]) {
            for (const [k, v] of Object.entries(next[field])) {
              const ext = instance.match(pkg.name, pkg.version).ext[field]
              if (field === meta) {
                assert.notEqual(v, pkg[field]?.[k])
                assert.notEqual(v, ext?.[k])
                for (const [n, prop] of Object.entries(v)) {
                  const m = Object.hasOwn(ext?.[k] || {}, n) ? ext[k] : pkg[field][k]
                  assert.equal(prop, m[n])
                }
              } else {
                assert.equal(v, Object.hasOwn(ext || {}, k) ? ext[k] : pkg[field][k])
              }
            }
          }
        }
      }
      return [instance, applied]
    })
    const code = result.state.error?.properties[1][0][3][1] ?? 'ok'
    stat[code] = (stat[code] ?? 0) + 1
  }
  const base = { name: 'a', version: '1.2.3', other: { id: 1 } }
  for (const raw of [undefined, null, false, {}, [], { a: {} }, { 'a@^1': {}, a: {} },
    { x: { bin: true } }, { 'a@^2': {} }, { a: { [dep]: { p: false } } }]) {
    for (const pkg of [undefined, null, {}, { name: '' }, base]) {
      await sample(raw, pkg)
    }
  }
  for (const current of [dep, opt, peer, meta]) {
    for (const change of [dep, opt, peer, meta]) {
      for (const key of ['b', 'c', 'constructor', '2', '🎶', 'valueOf', 'x.y', '']) {
        const after = change === meta ? { optional: true, custom: { z: 1 } } : { from: 1 }
        const value = current === meta ? { custom: { prev: 1 }, extra: [1], optional: false } : ['pkg']
        const pkg = { ...base, [current]: { b: value, '3': value } }
        const ext = { [change]: { [key]: after } }
        await sample({ 'a@^1': ext }, pkg)
        await sample({ a: { ...ext, [peer]: { [key]: '^1', b: '*', '3': '3' } } }, pkg)
      }
    }
  }
  for (const field of [dep, opt, peer, meta]) {
    for (const current of [undefined, null, false, {}, { a: undefined }, [], [{ key: 'z' }]]) {
      await sample({ a: { [field]: {} } }, { ...base, [field]: current })
      await sample({ a: { [field]: { p: field === meta ? {} : undefined } } }, { ...base, [field]: current })
    }
  }
  for (const ext of [
    { [dep]: { b: 1 }, [opt]: { b: 2 } },
    { [peer]: { toString: 'x' }, [meta]: { toString: { optional: true } } },
    { [dep]: { q: 0, '4': true, c: undefined }, [peer]: { b: [], a: 42 } },
    { [meta]: { missing: {} }, [dep]: { a: 'conflict' } },
  ]) {
    await sample({ a: ext }, { ...base, [opt]: { a: 2 } })
  }
  for (const code of ['ok', 'EEXTENSIONROOT', 'EEXTENSIONDELETE', 'EEXTENSIONFIELD', 'EEXTENSIONDUPDEP',
    'EEXTENSIONORPHANMETA', 'EEXTENSIONCONFLICT']) {
    assert.ok(stat[code], code)
  }
  for (const field of [dep, opt, peer]) {
    const { js, candidate } = await contrast(lib => {
      const spec = { marker: 42 }
      const result = new lib({ a: { [field]: { ['__proto__']: spec } } }).apply(base).pkg[field]
      assert.equal(Object.hasOwn(Object.prototype, 'marker'), false)
      return [Object.hasOwn(result, '__proto__'), Object.getPrototypeOf(result) === spec, result.marker]
    })
    assert.deepEqual(js.state.value[1].map(k => k[3][1]), [false, true, 42])
    assert.deepEqual(candidate.state.value[1].map(k => k[3][1]), [true, false, undefined])
  }
  for (const data of [null, [true, {}, {}], ['a', null, {}], ['a', {}, []],
    ['a', { bin: {} }, {}], ['a', {}, { [dep]: { p: 'bad' } }], ['a', {}, { [meta]: { p: 0 } }],
    ['a', { [meta]: { p: { a: -1 } } }, {}]]) {
    const result = await protect(() => callSync('arb.apply', data))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-apply', 'package-extensions', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
