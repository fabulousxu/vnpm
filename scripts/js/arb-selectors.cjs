'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const selectors = require('../../workspaces/arb-selectors.cjs')
const { callSync } = require('../../workspaces/bridge.cjs')

const tests = async (compare, protect) => {
  const names = ['a', '@org/a', '@org/_test', '@foo/.x', '@a/', 'A', 'long'.repeat(70), 'fs',
    'a+b', 'a!', '_bad', '.bad', '-bad', 'node_modules', '@.', 'favicon.ico', 'a:b', '😺', 'x\n']
  const ranges = ['', ' ', '\ufeff', '*', '1', '1.x || 2', 'v2.3.4', '1.2.3 - 2.0', '^2.0.0-rc.1',
    '1.2.3+foo', '>=1.0.0 <3', '0.01.00', '= v2', 'latest', 'x @ y', 'git+https://a/b',
    'file:dir', 'npm:foo@2', 'a@2', '1.2.3 || bad', 'bad 1', '<=0.0.0-0', '||']
  const others = ['', null, undefined, false, true, 0, NaN, 34, {}, ['x'], () => '', Symbol('n'), 2n]
  await compare(lib => lib.EXTENSION_FIELDS)
  for (const key of [...others, ...names, ...names.flatMap(n => ranges.map(r => n + '@' + r))]) {
    await compare(lib => lib.parseSelector(key))
  }
  for (const range of [...ranges, ...others]) {
    for (const v of ['0.0.0', 'v1.0.0', '1.5.9', '1.0.0-beta', '1.2.3+no',
      '01.02.003', '2.0.0-rc.2', 'bad', '', null, undefined, false, {}, 1, 1n]) {
      await compare(lib => lib.rangeMatches(range, v))
    }
  }
  const read = async raw => compare(lib => {
    const rules = lib === selectors ? lib.compile(raw) : new lib(raw).selectors
    for (const r of rules) {
      assert.equal(r.ext, raw[r.key])
    }
    return rules
  })
  for (const value of [null, false, true, '', '-', 0, 1, [], ['a'], {}, { a: 's' }, undefined]) {
    if (value !== undefined) {
      await read(value)
    }
    await read({ p: value })
    for (const field of [...selectors.EXTENSION_FIELDS, 'bin', '__proto__', 'devDependencies']) {
      await read({ a: {}, '@s/p@1': { [field]: value } })
      for (const k of ['p', 'a.b', '__proto__', 'name"']) {
        await read({ '@s/p@^2': { [field]: { [k]: value } } })
      }
    }
  }
  for (const raw of [
    { a: {}, b: {}, '@org/other': { dependencies: { q: '^2' } }, 'a@1': {} },
    { 'x@': false, 'bad@tag': [] }, { a: null, 'x@': {} },
    { a: { dependencies: { p: null }, scripts: {} } },
    { a: { peerDependenciesMeta: { p: false }, dependencies: { q: '-' } } },
    { a: { peerDependencies: { a: null }, optionalDependencies: { b: false } } },
    { constructor: { dependencies: { toString: 'ok' } }, '0': {}, z: {} },
  ]) {
    await read(raw)
  }
  for (const data of [null, false, ['key'], ['key', {}], ['fields', 1], ['rules'], ['invalid', null], ['match', '*']]) {
    const result = await protect(() => callSync('arb.selectors', data))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-selectors', 'package-extensions', selectors, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
