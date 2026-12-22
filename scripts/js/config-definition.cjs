'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const { Definition, build } = require('../../workspaces/config-definition.cjs')
const types = require('../../workspaces/config/lib/type-defs.js')
const original = createRequire(resolve(process.argv[2], 'package.json'))('@npmcli/config/lib/type-defs.js')
const tag = '@npmcli/config/lib/definitions/definition.js'
const list = t => [String, Boolean, Number, null, undefined, Array, t.path.type, t.url.type, Date,
  t.semver.type, t.Umask.type, true, 1, 0, '', 'a\n"b', [], [Array], [null, Boolean],
  [null, 'red', 'blue', Array], [Number, Array, String], [Boolean, 'green', 'red', 'blue'],
  [Boolean, String, Array], [1, 2, 3], [['X', Boolean], t.path.type, Array, ''], ['😀', ''],
  Array(4).fill('x'), [Array, Array, Boolean], ['one', null, 'two', String, Boolean],
  ['a', false, Boolean, '', Array], new Date(0), { toString: () => 'custom' }]
const tests = async (compare, protect) => {
  const inputs = C => list(C === Definition ? types : original)
  const fields = (type, value, extra) => ({ type, default: value, description: 'values', ...extra })
  const check = (def, type, C) => {
    assert.equal(Object.getPrototypeOf(def), C.prototype)
    assert.equal(def.type, type)
    return { ...def, type: null }
  }
  for (const value of [false, true, null, 'λ\\"', ['abc', 'def']]) {
    for (const extra of [{}, { short: 'q', hint: 'v', envExport: false }, { short: ['f', 'g'] },
      { usage: 'special', typeDescription: 'word', defaultDescription: 'absent' }]) {
      await compare(tag, C => {
        const entries = inputs(C).map((type, i) => ['option-' + i, fields(type, value, extra)])
        const defs = C === Definition ? build(entries)
          : Object.fromEntries(entries.map(([k, f]) => [k, new C(k, f)]))
        return entries.map(([k, f]) => check(defs[k], f.type, C))
      })
    }
  }
  for (let i = 0; i < list(types).length; i++) {
    for (const defaults of [{}, { short: ['a'], defaultDescription: 'fixed', hint: 'PARAM' }]) {
      await compare(tag, C => {
        const type = inputs(C)[i]
        const def = new C('k', fields(type, false, defaults))
        return [def.validate(), check(def, type, C)]
      })
    }
  }
  for (const key of [undefined, null, false, 0, '', 'key']) {
    for (const missing of ['type', 'description', 'default', 'unknown', 'other']) {
      await compare(tag, C => {
        const spec = { ...fields(null, 1), unknown: 1, other: false }
        delete spec[missing]
        return new C(key, spec)
      })
      await compare(tag, C => {
        const def = new C('original', fields(null, 1))
        def.key = key
        delete def[missing]
        return def.validate()
      })
    }
  }
  for (const key of ['type', 'key', 'description', 'default']) {
    await compare(tag, C => {
      const def = new C('key', fields(null, 1))
      delete def[key]
      return def.validate()
    })
  }
  const sample = ['a', null, null, false, false, ['path']]
  const cases = [null, ['build', [null]], ['validate', []], ['validate', ['k', true, [], [null]]],
    ['examples', [null]], ['examples', [sample.slice(0, 5).concat([[]])]],
    ['examples', [['k', 1, null, true, true, []]]], ['examples', [['k', null, null, true, true, ['bad']]]]]
  for (const value of cases) {
    const r = await protect(tag, () => call('config.definition', value))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-definition.jsonl', { [tag]: Definition }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
