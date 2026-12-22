'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const canonical = require('../../workspaces/arb-canonical.cjs')
const { call } = require('../../workspaces/bridge.cjs')

const tests = async (compare, protect, contrast, old) => {
  for (const key of Object.keys(canonical)) {
    assert.equal(canonical[key].length, old[key].length)
    assert.equal(canonical[key].name, old[key].name)
  }
  const values = [undefined, null, true, false, '', '中文', '\\b\b\n\r\0', '\ud800', '\udcfe',
    0, -0, 1e23, 1e-7, 1e-6, NaN, Infinity, BigInt(13), Symbol('x'), () => 0, new Date(0),
    { a: undefined }, { b: 1, a: 'x' }, [null, undefined, , false], Object.create(null),
    new Map([['a', 'b']]), Buffer.from([3, 4])]
  for (const value of values) {
    for (const input of [value, [value], { x: value }, { dependencies: { b: '1', a: value } }]) {
      for (const key of Object.keys(canonical)) {
        const { state } = await compare(api => api[key](input))
        if (typeof value === 'bigint') {
          assert.equal(state.error.name, 'TypeError')
        }
      }
    }
  }
  const keys = ['😀', '\ue000', '\ud800', '0', '12', '2', 'alpha', 'é', 'e\u0301', '\n',
    'quote"', '🧩', 'constructor', 'toJSON', '__proto__', '\u0000', '']
  for (let i = 0; i < keys.length; i++) {
    for (const order of [keys.slice(i).concat(keys.slice(0, i)), [...keys].reverse()]) {
      const { state } = await compare((api, effects) => {
        const obj = {}
        for (const key of order) {
          Object.defineProperty(obj, key, {
            enumerable: true,
            get () { effects.push(key); return { ['k' + i]: key, a: ['item'] } },
          })
        }
        const result = [api.canonicalStringify(obj), api.canonicalHash(obj)]
        assert.match(result[1], /^sha512-/)
        return result
      })
      assert.equal(state.error, undefined)
    }
  }
  const x = { a: { z: '1', b: '0' }, b: ['x', null] }
  const y = { b: ['x', null], a: { b: '0', z: '1' } }
  assert.equal(canonical.canonicalHash(x), canonical.canonicalHash(y))
  assert.notEqual(canonical.canonicalHash(x), canonical.canonicalHash({ ...y, b: [null, 'x'] }))
  for (const malformed of [0, {}, ['object', [[]]], ['object', [[[[70000], 'bad'], null]]],
    ['array', [true]], ['object', [[1, null]]]]) {
    const result = await protect(() => call('arb.canonical', malformed))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-canonical', 'package-extensions', canonical, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
