'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const defs = require('../../workspaces/config/lib/type-defs.js')
const describe = require('../../workspaces/config/lib/type-description.js')
const mask = require('../../workspaces/config/lib/umask.js')
const old = createRequire(resolve(process.argv[2], 'package.json'))
const orig = old('@npmcli/config/lib/type-defs.js')
const masks = '@npmcli/config/lib/umask.js'
const types = '@npmcli/config/lib/type-description.js'
const table = lib => lib === describe ? defs : orig

const tests = async (compare, protect) => {
  assert.deepStrictEqual(Object.keys(defs), Object.keys(orig))
  for (const key of Object.keys(defs)) {
    const a = defs[key]
    const b = orig[key]
    assert.deepStrictEqual(Object.keys(a), Object.keys(b))
    assert.equal(a.description, b.description)
    assert.equal(a.type.name, b.type.name)
    assert.equal(a.validate?.name, b.validate?.name)
    assert.equal(a.validate?.length, b.validate?.length)
    if (!['Umask', 'semver'].includes(key)) {
      assert.equal(a.type, b.type)
    }
    await compare(types, lib => lib(table(lib)[key].type).map(v => v === table(lib)[key].type ? 'identity' : v))
  }
  const other = () => {}
  for (const sample of [null, undefined, false, true, 0, 'hello', [undefined, [null, undefined]],
    {}, 'number', Array, [], other, [Array, other, , 'a', 'b', 'a', Boolean, [Number, [Date]]]]) {
    await compare(types, lib => {
      const canonical = entry => entry === other ? 'same instance' : entry === Array ? 'Array' :
        Array.isArray(entry) ? entry.map(canonical) : entry
      return lib(sample).map(canonical)
    })
  }
  const strange = [null, undefined, [], {}, Symbol('x'), false, true, 1n, new String('1')]
  const numbers = [0, -0, 1, 7, 8, 511, 511.999999, 512, 512.99, 1.5, -1, -0.01, -1000.5,
    Number.MAX_VALUE, Number.MIN_VALUE, NaN, Infinity, -Infinity]
  const texts = ['0', '00', '0o', '0O77', '0o0', '0o007', '0777', '01000', '0o77777', '08', '09',
    '1', '511', '512', '777', '00000', ' 1', '7 ', '07\n', '3.5', '-1', '0x10', '123abc',
    '٠', '+1', '1e10', '', '8'.repeat(30), '7'.repeat(400), '0o' + '7'.repeat(400)]
  const validate = (kind, value) => (lib, opts, effects) => {
    const data = { key: 'unchanged' }
    const valid = table(lib)[kind].validate(data, 'key', value)
    effects.push(data)
    return valid
  }
  for (const value of [...strange, ...numbers, ...texts]) {
    await compare(masks, lib => lib.parse(value))
    await compare(types, validate('Umask', value))
    await compare(types, validate('path', value))
  }
  for (const value of ['./x', '.', '/a/../b', '~/a', '~\\b', '~', 'false', 'foo bar', '\0']) {
    await compare(types, validate('path', value))
  }
  for (const value of [...strange, ...numbers, ...texts, 'v1.2.3', 'v0.0.0+meta', '=1.2.3',
    ' 1.2.3-rc.1+build.01 ', '1.2.3-01', '1.x', '1.2.3-foo+build', 'v1.2.3+',
    '9007199254740991.0.0', '9007199254740992.0.0', '0.0.1-' + 'a'.repeat(250),
    '0.0.1-' + 'b'.repeat(251), 'v2.3.4-beta.2+abc', '1.2.3.4']) {
    await compare(types, validate('semver', value))
  }
  for (const [key, invalid] of [['semver', [0, null, []]], ['mask', ['p', null, {}, ['text', 7],
    ['floor', true], ['no', '1']]], ['descriptions', [0, 1, {}]]]) {
    for (const raw of invalid) {
      const r = await protect(masks, () => call('config.' + key, raw))
      assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
    }
  }
}

runCases('config-types.jsonl', { [masks]: mask, [types]: describe }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
