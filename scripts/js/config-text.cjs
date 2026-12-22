'use strict'

const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const field = '@npmcli/config/lib/env-replace.js'
const list = '@npmcli/config/lib/parse-allow-scripts-list.js'
const replace = require('../../workspaces/config/lib/env-replace.js')
const split = require('../../workspaces/config/lib/parse-allow-scripts-list.js')

const tests = async (compare, protect) => {
  const ref = name => '${' + name + '}'
  const read = value => env => (lib, opts, effects) => lib(value, new Proxy(env, {
    get (obj, key) {
      effects.push(key)
      return obj[key]
    },
  }))
  const env = Object.assign(Object.create({ inherited: 'prototype' }), {
    foo: ref('bar'), bar: 'value\\', 'with space': 7, '空': null, number: 0, flag: false,
    'new\nline': 'nl', '§': { toString: () => 'X' }, symbol: Symbol('value'), '?': 'mark',
  })
  for (const name of ['', 'missing', 'foo', 'bar', 'with space', 'number', '空', 'flag',
    'foo?', 'foo？', 'foo$', 'x{foo', 'inherited', 'new\nline', '§', 'symbol', ref('bar'), 'a}b']) {
    for (const suffix of ['', '?']) {
      for (let i = 0; i <= 9; i++) {
        const raw = '💡' + '\\'.repeat(i) + ref(name + suffix) + ref('foo') + ref('bar') + ref('missing?')
        await compare(field, read(raw)(env))
      }
    }
  }
  for (const raw of [null, undefined, 2, {}, [], true, '', new String(ref('foo')), 'unmatched${',
    'a$$${bar} tail', '${broken${bar}', '${${foo}}', '${foo}${foo?}${foo}', '${foo?}\\\\${bar}']) {
    await compare(field, read(raw)(env))
  }
  for (const raw of ['plain', ref('x'), '\\' + ref('x'), ref('x?') + ref('x')]) {
    for (const failure of [0, 1, 2, 3, 4]) {
      await compare(field, (lib, opts, effects) => lib(raw, {
        get x () {
          effects.push(effects.length)
          if (effects.length === failure) {
            throw new Error('failed read')
          }
          return effects.length
        },
      }))
    }
  }
  const values = ['', '  a, b', ',a , ,', '@s/a@1, p@file:../a', '\r\n', 'a, ,a,a', 'b, c, ',
    '\uFEFF@\u00a0', '　x　', '\u200b,\n 💡', 'git+file:///test#a,b', 1, null, false,
    Symbol('no'), [1], { toJSON: () => assert.fail('non-string crossed the protocol boundary') }]
  for (const a of values) {
    await compare(list, lib => lib(a))
    for (const b of values) {
      await compare(list, lib => lib([a, , b, a]))
    }
  }
  for (const [key, invalid] of [['replace', [0, null, [], {}, true]], ['list', ['p', null, {}, [1], ['p', null]]]]) {
    for (const raw of invalid) {
      const r = await protect(field, () => call('config.' + key, raw))
      assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
    }
  }
}

runCases('config-text.jsonl', { [field]: replace, [list]: split }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
