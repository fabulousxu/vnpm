'use strict'

const t = require('tap')
const impl = '../vnpm-adapter/workspaces/'
const Extension = require(impl + 'arborist/lib/package-extensions.js')

t.test('host values and UTF-16 keys', async t => {
  const { canonicalStringify, canonicalHash, parseSelector, rangeMatches } = Extension
  t.throws(() => parseSelector(null), { code: 'EEXTENSIONSELECTOR' })
  t.equal(canonicalStringify({ '\ud800': ['x', undefined, 2] }), '{"\\ud800":["x",,2]}')
  t.equal(canonicalStringify(undefined), undefined)
  t.throws(() => canonicalHash(undefined), { code: 'ERR_INVALID_ARG_TYPE' })
  t.equal(rangeMatches(false, 4), false)
  t.equal(rangeMatches(null, 4), true)
  t.equal(rangeMatches('^1', 4), false)
  for (const v of [0, null, false, 'x', '-', {}, []]) {
    if (v === false || v === null || v === '-') {
      t.throws(() => new Extension({ p: { dependencies: { x: v } } }), { name: 'x' })
    } else {
      t.equal(new Extension({ p: { dependencies: { x: v } } }).apply({ name: 'p' }).pkg.dependencies.x, v)
    }
  }
})

t.test('mutable selector array and current keys', async t => {
  const instance = new Extension({ a: {} })
  t.equal(instance.match(null, '1.0.0'), null)
  t.equal(instance.wouldMatch(1), false)
  t.equal(instance.wouldMatch('a'), true)
  t.equal(instance.wouldMatch('absent', '1.0.0'), false)
  instance.selectors.push({ key: 'x', name: 'a', range: null, ext: {} })
  t.throws(() => instance.match('a', false), { name: 'a', version: false, selectors: ['a', 'x'] })
  t.throws(() => instance.match('a', '1.0.0'), { name: 'a', version: '1.0.0' })
  t.equal(instance.apply({ name: 'b' }), null)
})

t.test('reject indexes outside this call', async t => {
  const bridge = require(impl + 'bridge.cjs')
  const { callSync } = bridge
  const file = require.resolve(impl + 'arb-apply.cjs')
  const saved = require.cache[file]
  try {
    delete require.cache[file]
    for (const index of [-1, 'bad', 0]) {
      bridge.callSync = () => [true, { pkg: { dependencies: { a: index } } }]
      const { applyRule } = require(file)
      t.throws(() => applyRule({}, { ext: {} }), { code: 'EAPIPROTOCOL' })
      delete require.cache[file]
    }
  } finally {
    bridge.callSync = callSync
    require.cache[file] = saved
  }
})
