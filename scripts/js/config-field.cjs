'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const parse = require('../../workspaces/config/lib/parse-field.js')
const defs = require('../../workspaces/config/lib/type-defs.js')
const old = createRequire(resolve(process.argv[2], 'package.json'))
const orig = old('@npmcli/config/lib/type-defs.js')
const field = '@npmcli/config/lib/parse-field.js'
const invoke = (value, tags, platform = 'linux', element = false, home = '/other/home') =>
  (lib, opts, effects) => {
    const env = new Proxy({ x: 'false', y: '  17 ', p: '~/path', list: 'a\n\nb', w: '~\\foo' }, {
      get (obj, key) {
        effects.push(['get', key])
        return obj[key]
      },
    })
    const types = Object.create(null)
    Object.defineProperty(types, 'k', {
      get () {
        effects.push(['types'])
        const entries = tags.map(tag => (lib === parse ? defs : orig)[tag].type)
        return entries.length === 1 ? entries[0] : entries
      },
    })
    const result = lib(value, 'k', { types, platform, home, env }, element)
    effects.push(['same', Object.is(result, value)])
    return result
  }

const tests = async (compare, protect) => {
  const profiles = [[], ['String'], ['path'], ['Umask'], ['Number'], ['Boolean'], ['Date'], ['url'],
    ['Boolean', 'String'], ['Boolean', 'Number'], ['path', 'Umask'], ['String', 'Date', 'path'],
    ['Umask', 'Number'], ['String', 'Number'], ['Array'], ['Array', 'Boolean'], ['Array', 'Number'],
    ['Array', 'Date'], ['Array', 'path'], ['Array', 'Umask']]
  const values = ['', ' ', ' false ', 'true', 'null', 'undefined', 'False', '${x}', '${p}', '${y}', '${list}',
    '\\${x?}', '${z?}', '${z}', '\u00a0true\u00a0', '00', '08', '0777', '0o10', '0x10', '3.5',
    'NaN', '-0', '+Infinity', '2026-01-01T00:00:00Z', '2020', 'a\r\n\r\nb', ' true\n\n false ',
    ' ${x}\n\n${x}  ', '\n\nu\n\n\n\nv\n\n', '  ~/a//b/../c ', '~\\foo']
  for (const tags of profiles) {
    for (const value of values) {
      await compare(field, invoke(value, tags))
    }
    for (const value of [null, false, 1, undefined, { a: 1 }, [], [' a ', , 0, null, ['1']],
      ['x\n\ny', '${x}', 'undefined'], ['0', false, '~/', '2020', '${list}']]) {
      await compare(field, invoke(value, tags))
    }
    for (const value of ['a\n\nb', '${list}', [' a ', '  b']]) {
      await compare(field, invoke(value, tags, 'linux', true))
    }
  }
  for (const platform of ['linux', 'win32']) {
    for (const home of [null, '', '/a/b', 'relative', '/']) {
      for (const value of ['~', '~/foo', '~\\foo', '~//abs', '~/../hi', '${w}', '${p}', '.']) {
        await compare(field, invoke(value, ['path'], platform, false, home))
      }
    }
  }
  for (const value of [{ untouched: true }, 0, null, true, '0', []]) {
    await compare(field, lib => lib(value, 'k'))
  }
  const ok = [false, false, false, false, false, false, false, false, 'raw']
  for (const value of [null, 0, {}, true, ['x'], [ok, []], [ok, [...ok, false]], [ok.slice(1)],
    ...ok.map((_, i) => [ok.toSpliced(i, 1, null)])]) {
    const r = await protect(field, () => call('config.fields', value))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-field.jsonl', { [field]: parse }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
