'use strict'

// workspaces/arborist/test/override-set.js: constructor, key precedence,
// semantic conflicts, and nearest common ancestors. Record cycles as
// references to the actual objects, keeping all log arguments in order.
const assert = require('node:assert/strict')
const { shape } = require('./api-live.cjs')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const OverrideSet = require('../../workspaces/arborist/lib/override-set.js')

const rows = root => [root, ...[...root.children.values()].flatMap(rows)]
const view = (all, item) => {
  const { name, key, keySpec, value, parent, children } = item
  return [Object.keys(item), name, key, keySpec, value, item.isRoot, all.indexOf(parent),
    [...children].map(([k, v]) => [k, all.indexOf(v)]),
    [...item.ancestry()].map(n => all.indexOf(n)),
    [...item.ruleset].map(([k, v]) => [k, all.indexOf(v)])]
}

const build = input => C => {
  const overrides = structuredClone(input)
  const root = new C({ overrides })
  const all = rows(root)
  return [overrides, all.map(n => view(all, n))]
}

const shadow = (keys, fail) => (C, log) => {
  const root = new C({ overrides: {} })
  const identity = {}
  let reads = 0
  const translate = k => k === 3 ? identity : k
  const children = keys.map(([check, change], id) => {
    let key = check
    return {
      get key () {
        log.push([id, key])
        if (++reads === fail) {
          throw Object.assign(new Error('key read'), { id, reads })
        }
        const before = key
        key = change
        return translate(before)
      },
    }
  })
  root.children = new Map(children.map((v, i) => [i, v]))
  return [...root.ruleset].map(([k, n]) => [k === identity ? 3 : k, children.indexOf(n)])
}

const pair = (first, second, mode) => (C, effects) => {
  const left = new C({ overrides: { l: { x: first }, r: { x: second } } })
  const right = mode === 0 ? left : new C({
    overrides: mode === 1 ? { r: { x: second }, l: { x: first } } : { r: { x: second } },
  })
  const objects = [...rows(left), ...rows(right)]
  const a = left.children.get('l')
  const b = right.children.get('r')
  const ref = item => item instanceof C ? objects.indexOf(item) : item
  const emit = process.emit
  process.emit = function (event, ...args) {
    if (event === 'log') {
      effects.push(args.map(ref))
      return true
    }
    return emit.call(this, event, ...args)
  }
  try {
    return [left.isEqual(right), a.childrenAreEqual(b), a.isEqual(b),
      C.haveConflictingRules(a, b), C.doOverrideSetsConflict(a, b),
      ref(C.findSpecificOverrideSet(a, b)), ref(C.findCommonAncestor(a, b)),
      ref(C.findSpecificOverrideSet(a, left)), ref(C.findSpecificOverrideSet(left, a))]
  } finally {
    process.emit = emit
  }
}

const request = (mode, selector, value, name, spec, fallback = '2') => (C, effects) => {
  const root = new C({ overrides: { branch: { ['x@' + selector]: value }, 'x@4': '5' } })
  const all = rows(root)
  const branch = root.children.get('branch')
  const item = {
    get name () { effects.push('name'); return name },
    get rawSpec () { effects.push('raw'); return spec },
    get spec () { effects.push('spec'); return fallback },
    get version () { effects.push('version'); return spec },
  }
  const chosen = branch[mode](item)
  if (chosen !== null) {
    assert(all.includes(chosen))
  }
  return chosen === null ? null : all.indexOf(chosen)
}

const tests = async (compare, protect) => {
  await compare(C => [C.name, C.length, Object.getOwnPropertyNames(C),
    Object.getOwnPropertyNames(C.prototype)])
  for (const input of [null, undefined, 0, true, '', '*', [], {}, { '.': '' }, { x: null },
    { 'github:o/r': '1' }, { 'bad name': '' }, { '@s/a': { '.': '', 'x@1': '2' } },
    { 4: '2', 1: { '.': '1', a: '' } }, { x: '1', y: { x: '2', y: { x: '3' } } },
    { 'x@1': false, 'x@2': { '.': true } }, { ['__proto__']: '1', constructor: '2' }]) {
    await compare(build(input))
  }
  for (let mask = 0; mask < 4096; mask++) {
    const keys = [0, 4, 8].map(i => [(mask >> i) & 3, (mask >> (i + 2)) & 3])
    const trace = await compare(shadow(keys))
    const expected = new Map()
    for (const [i, [probe, write]] of keys.entries()) {
      if (!expected.has(probe)) {
        expected.set(write, i)
      }
    }
    assert.deepStrictEqual(trace.state.value, shape([...expected]))
  }
  for (let i = 1; i <= 6; i++) {
    const { state } = await compare(shadow([[0, 1], [2, 3], [2, 1]], i))
    assert(state.error)
  }
  const values = ['1', '^1.2.3', '<1', '>=2.0.0', '1 || 3', '*', 'next', 'file:./local',
    'github:test/x', '$x', 'npm:y@^2', 'bad tag', '2.0.1-rc.1', '01.2.3', '1.0.0+build']
  for (const a of values) {
    for (const b of values) {
      for (const mode of [0, 1, 2]) {
        await compare(pair(a, b, mode))
      }
    }
  }
  for (const key of ['*', '1', '1.2.3', '^2', '1 || 3', 'next', '01.0.0', '2.0.0-rc.1']) {
    for (const value of ['2', '*', '$x', 'next']) {
      for (const name of ['x', 'absent']) {
        for (const spec of [...values, 'npm:z@1', 'npm:z@next', 'github:o/r#semver:^1',
          'github:o/r#semver:2', 'file:./a.tgz', 'https://registry.invalid/x.tgz',
          '4.0.0', '3.0.1', '', null, undefined]) {
          await compare(request('getEdgeRule', key, value, name, spec))
        }
        for (const spec of ['0.0.0', '1.0.0', '1.2.3', '2.0.0-rc.1', '2.2.0',
          '3.3.0', '4.0.0', '5.0.1', 'bad', '', 0, 1, null, undefined, {}, { prerelease: [] }]) {
          await compare(request('getNodeRule', key, value, name, spec))
          await compare(request('getMatchingRule', key, value, name, spec))
        }
      }
    }
  }
  for (const args of [[], null, ['visible', null], ['visible', [[1]]], ['visible', [[0, -1]]],
    ['intersection', null, '*'], ['version', false, '1'], ['conflict', 1, '', '', ''],
    ['select', true, false, null]]) {
    const { state } = await protect(() => call('arb.overrides', args))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-overrides', 'override-set', OverrideSet, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
