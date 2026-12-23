'use strict'

// workspaces/arborist/test/shrinkwrap.js, toString options. The commit
// method is observed separately from this formatter with a live toJSON.
const assert = require('node:assert/strict')
const { run, old } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const format = require('../../workspaces/arb-lock-format.cjs')
const Native = require('../../workspaces/arborist/lib/shrinkwrap.js')
const Shrink = old('@npmcli/arborist/lib/shrinkwrap.js')
const reference = { order: Shrink.keyOrder, render: (s, opts) => Shrink.prototype.toString.call(s, opts) }
const native = { order: Native.keyOrder, render: (s, opts) => format(s, Native.keyOrder, opts) }
const sample = (mode, space, eol, make) => (api, effects) => {
  const value = make(effects)
  const state = {
    get indent () { effects.push('indent'); return space },
    get newline () { effects.push('newline'); return eol },
    toJSON () { effects.push('data'); return value },
  }
  const options = { get format () { effects.push('format'); return mode } }
  return api.render(state, options)
}

const make = events => {
  const shared = { version: '1.0.0', name: 'n', '1': 1, '0': 0, a: ['x', { z: 0, a: {} }] }
  return {
    dependencies: { z: shared, x: shared }, packages: { 'node_modules/δ': shared, '': shared },
    lockfileVersion: 2, requires: true, name: 'root', version: '2.0.0',
    at: new Date('2020-02-01Z'), f: undefined, n: null, emoji: '😀', scores: [NaN, Infinity, 1e-8],
    get getter () { events.push('getter'); return 42 },
    out: { toJSON (k) { events.push(k); return { z: 1, a: false } } },
  }
}

const tests = async (compare, protect) => {
  for (const space of [null, 0, 2, -3, 11.5, '\t', '                ', 'ab', true]) {
    for (const format of [undefined, true, false, 0, null, -1, 1, 12, '', ' ', '\t', [], {}]) {
      for (const newline of [undefined, '\r\n', '\n', '\r', '', '$&!', 'x']) {
        await compare(sample(format, space, newline, make))
      }
    }
  }
  const keys = ['z', 'Z', 'z2', 'z10', 'あ', '0', '1', 'name', 'Name', 'version', 'packages',
    'dependencies', 'a', 'A', 'α', '\uD800', 'á', 'á', 'e', 'É', 'ä', '😀']
  for (let mask = 0; mask < 512; mask++) {
    const entries = keys.map((key, i) => [key, mask & (1 << (i % 9)) ? {} : i])
    if (mask & 1) {
      entries.reverse()
    }
    await compare(sample(true, 1, '\n', () => Object.fromEntries(entries)))
  }
  for (const make of [() => null, () => undefined, () => true, () => 2n,
    () => { const obj = {}; obj.a = obj; return obj },
    () => ({ toJSON () { throw new Error('format interrupted') } }),
    () => [{ z: [], a: {}, name: null }, []], () => ({})]) {
    await compare(sample(true, 2, '\n', make))
  }
  await compare((api, effects) => {
    const previous = api.order.slice()
    try {
      api.order.splice(0, 0, 'getter', 'requires', 'out')
      return api.render({ toJSON: () => make(effects) })
    } finally {
      api.order.splice(0, api.order.length, ...previous)
    }
  })
  for (const data of [false, [[1]], [[true, 'a']], [[false, -1]], [[true, 0.5]]]) {
    const { state } = await protect(() => call('arb.lockFormat', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-lock-format', 'shrinkwrap', native, tests, reference)
  .catch(error => { console.error(error); process.exitCode = 1 })
