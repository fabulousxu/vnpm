'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { writeFileSync, mkdirSync } = require('node:fs')
const { createRequire } = require('node:module')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const { project, projections, bind } = require('../../workspaces/config-projection.cjs')
const Definition = require('../../workspaces/config/lib/definitions/definition.js')
const { entries } = require('../../workspaces/config/catalog.json')
const original = createRequire(resolve(process.argv[2], 'package.json'))('@npmcli/config/lib/definitions')
const tag = '@npmcli/config/lib/definitions/definition.js'
const { flatten, known } = projections(entries.map(([k]) => k))

const tests = async (compare, protect) => {
  const run = async (name, fn, key, value, initial = {}, extra = {}, fail = false) => {
    const result = await compare(tag, (C, opts, effects) => {
      const obj = { ...extra }
      Object.defineProperty(obj, key, {
        get () { effects.push(['read', key]); return value },
        enumerable: true,
      })
      let observing = true
      const trace = who => ({
        get (o, k) {
          if (observing) {
            effects.push(['get', who, k])
          }
          return o[k]
        },
        set (o, k, v) { effects.push(['set', who, k, v === value]); o[k] = v; return true },
      })
      const start = { ...initial }
      if (start.retry) {
        start.retry = new Proxy({ ...start.retry }, trace('retry'))
      }
      if (start.search) {
        start.search = new Proxy({ ...start.search }, trace('search'))
      }
      const flat = new Proxy(start, trace('flat'))
      const def = { flatten: C === Definition ? fn : original.definitions[name].flatten }
      try {
        const ret = def.flatten(key, obj, flat)
        return [ret, start]
      } finally {
        observing = false
        effects.push(['final', start])
      }
    })
    assert.equal(!!result.state.error, fail, key)
  }

  let count = 0
  for (const [key, fields] of entries) {
    if (fields.flatten === 'copy') {
      count++
      for (const value of [null, { key }, [1, { x: false }]]) {
        await run(key, flatten, key, value)
      }
    }
  }
  assert.equal(count, 102)
  for (const key of ['example', 'with-dash', 'a--b', '-É-x', '--ABC---z', '123-', 'dash-0', 'a-1-b']) {
    await run('_auth', flatten, key, [key])
  }
  const keys = ['x', 'X:registry', '@:REGISTRY', 'a@pkg:registry', '//h/:email', '/x',
    '////', 'e\n@:registry', '@\n:registry', '@a:registry\r', 'foo@bar\u2029@:registry',
    '@pkg:registry/', '@x:regiſtry', '@\r:registry', '@\u2028:registry', 'x@a:@:Registry']
  const projected = project(keys)
  for (const key of keys) {
    const obj = { [key]: { synthetic: 1 } }
    const output = original.flatten(obj, {})
    assert.equal(projected.get(key)[1], Object.hasOwn(output, key))
    await compare(tag, C => C === Definition ? (projected.get(key)[1] ? obj : {}) : original.flatten(obj))
  }

  mkdirSync('ca-directory')
  const delimit = '-----END CERTIFICATE-----'
  const certs = ['', ' ', '\r\nabc\r\n' + delimit + '\r\n', 'a' + delimit + 'b' + delimit, '\ufeffxyz\n', delimit]
  certs.forEach((s, i) => writeFileSync('ca-' + i, s))
  const spec = {
    access: [null, 'private', 'public', 'other'],
    'allow-scripts': [undefined, 'x, y', ['a', 'b, c'], false, [1, 'ok', null]],
    cache: ['a/../b', '', '/tmp/synthetic'],
    'cache-max': [-1, 0, 1, Infinity, undefined, NaN],
    'cache-min': [9998, 9999, '10000', Infinity, -1],
    cafile: [null, '', 'missing', ...certs.map((_, i) => 'ca-' + i)],
    color: [false, 'always', true, 1],
    description: [true, false, null],
    'fetch-retries': [1, 'two'], 'fetch-retry-factor': [1, 2],
    'fetch-retry-maxtimeout': [10, null], 'fetch-retry-mintimeout': [1, null],
    'fetch-timeout': [200, null],
    'lockfile-version': [0, 4, null, '01', '0xf', 'abc', false],
    loglevel: ['silent', 'warn', 'silly'], maxsockets: [null, 1, Infinity],
    'min-release-age': [null, undefined, 0, 1, 0.5, -2, '1'],
    'min-release-age-exclude': [[], ['a, b', ' b,x,,', 'a', 3, 'Ü', ' ü '], [null, '', ',', ' ']],
    noproxy: ['', 'x', ['a', 'b'], []],
    progress: [true, false, 'always'],
    scope: ['', '@a', 'id', false, 0, 1],
    'script-shell': [null, '', false, '/bin/sh'],
    searchexclude: ['AbC', 'ÀÜ'], searchlimit: [10, 0, '1'],
    searchopts: ['s&x=2&x=3', 'x=y+z', undefined], searchstaleness: [20, -1],
    'strict-ssl': [true, false], tag: ['beta', 'v', 'latest'],
  }
  assert.deepEqual([...known].filter(([, [, , action]]) => action).map(([k]) => k), Object.keys(spec))
  const now = Date.now
  Date.now = () => 1700000000000
  try {
    for (const [key, values] of Object.entries(spec)) {
      const fn = bind(known.get(key)[2])
      assert.equal(fn.name, 'flatten')
      assert.equal(fn.length, 3)
      for (const value of values) {
        await run(key, fn, key, value)
        await run(key, fn, key, value, { retry: { other: 2 }, search: { other: true }, before: 3 }, { before: null })
      }
    }
    for (const [key, value] of [['cafile', 'ca-directory'], ['min-release-age-exclude', 'x'], ['searchexclude', 1]]) {
      await run(key, bind(known.get(key)[2]), key, value, {}, {}, true)
    }
  } finally {
    Date.now = now
  }
  for (const arg of [null, ['keys', [1]], ['exclude', [null]], ['progress', false]]) {
    const r = await protect(tag, () => call('config.projection', arg))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-projection.jsonl', { [tag]: Definition }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
