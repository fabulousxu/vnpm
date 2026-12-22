'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const Native = require('../../workspaces/arborist/lib/case-insensitive-map.js')
const { callSync } = require('../../workspaces/bridge.cjs')

const tests = async (compare, protect) => {
  const [form, units] = callSync('arb.caseMap', null)
  assert.equal(form, 'NFKD')
  assert.deepEqual(units, Array.from({ length: 128 }, (_, i) => i).filter(i => i < 65 || i > 90))
  for (let top = 0; top < 256; top++) {
    const result = await compare(Class => {
      const trace = Buffer.alloc(512)
      const item = {}
      for (let low = 0; low < 256; low++) {
        const unit = top * 256 + low
        const key = String.fromCharCode(unit)
        const other = key.normalize(form).toLowerCase()
        const map = new Class([[key, 1], [item, 2]])
        assert.equal(map.has(other), true)
        trace[2 * low] = map.get(other)
        assert.equal(map.set(other, 3), map)
        assert.deepEqual([...map], [[item, 2], [other, 3]])
        trace[2 * low + 1] = map.get(key)
        assert.equal(map.delete(key), true)
        assert.equal(map.delete(other), undefined)
        assert.deepEqual([...map], [[item, 2]])
      }
      return trace
    })
    assert.equal(result.state.error, undefined)
  }
  const a = {}
  const b = {}
  const sym = Symbol('same')
  const keys = [null, undefined, 'Undefined', true, false, a, b, sym, Symbol('same'), NaN, 'nan', 'NAN',
    0, -0, '', 1, '1', '@s/Foo', '@S/FOO', '@s/foo', 'é', 'e\u0301', 'ΚΟΣ', 'κοσ', 'κος',
    'ﬃ', 'FFi', 'Ａ', 'a', '𝔄', 'K', 'k', 'I\u0307', 'İ', '\0', '__proto__']
  for (let i = 0; i < keys.length; i++) {
    const ordered = keys.slice(i).concat(keys.slice(0, i))
    for (const clear of [0, 1]) {
      const state = await compare(Class => {
        const map = new Class(ordered.map((k, n) => [k, n % 5 ? n : undefined]))
        const omitted = {}
        assert.equal(map.has(omitted), false)
        assert.equal(map.get(omitted), undefined)
        const view = () => [...map].map(([k, value]) => [keys.indexOf(k), value])
        const before = view()
        const lookups = keys.map(k => [map.has(k), map.get(k)])
        if (clear) {
          map.clear()
        }
        const removed = ordered.slice(0, 15).map(k => map.delete(k))
        for (const k of ordered.slice(5, 12)) {
          assert.equal(map.set(k, 'new'), map)
        }
        return [before, lookups, removed, view(), map.size]
      })
      assert.equal(state.state.error, undefined)
    }
  }
  for (const key of ['x', 'X', 'A-Z', 'αΒ', '@a/hello', '', null, 1, 'Å', 'Ａ', '𝕩', 'a\ud800']) {
    await compare((Class, effects) => {
      const { normalize, toLowerCase } = String.prototype
      try {
        String.prototype.normalize = function (form) {
          effects.push(['normalize', String(this), form])
          return normalize.call(this, form)
        }
        String.prototype.toLowerCase = function () {
          effects.push(['lowercase', String(this)])
          return toLowerCase.call(this)
        }
        const map = new Class([[key, 7]])
        return [map.get(key), map.has(key), map.delete(key), map.get(key)]
      } finally {
        String.prototype.normalize = normalize
        String.prototype.toLowerCase = toLowerCase
      }
    })
  }
  for (const payload of [false, 'NFKD', [], 1, {}]) {
    const result = await protect(() => callSync('arb.caseMap', payload))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-casemap', 'case-insensitive-map', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
