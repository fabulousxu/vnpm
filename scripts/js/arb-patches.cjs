'use strict'

const assert = require('node:assert/strict')
const { mkdirSync, writeFileSync, symlinkSync, linkSync, truncateSync, readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { run } = require('./arb-live.cjs')
const Native = require('../../workspaces/arborist/lib/patched-dependencies.js')
const { call } = require('../../workspaces/arb-client.cjs')

const path = resolve('patch-project')
const spec = part => ({ name: 'p', spec: part })
const child = (name, version, extra) => ({ name, version, edgesIn: [], ...extra })
const runTree = (rules, nodes, options = {}) => async (api, effects) => {
  const tree = { package: { patchedDependencies: rules && { ...rules } }, inventory: new Set(structuredClone(nodes)) }
  try {
    return await api.resolvePatchedDependencies(tree, { path, ...options })
  } finally {
    effects.push([Object.hasOwn(tree.package, 'patchedDependencies'), tree.package, [...tree.inventory]])
  }
}

const tests = async (compare, protect, contrast) => {
  mkdirSync(path)
  mkdirSync(path + '/inner')
  writeFileSync(path + '/one', 'test patch\n')
  writeFileSync(path + '/inner/two', Buffer.from([0, 1, 2, 255]))
  writeFileSync(path + '/empty', '')
  for (const name of ['', 'a', 'p', '@scope/pkg', '@', '@a/b/c', '雪', '😀', 'p@1', 'name with space']) {
    for (const suffix of ['', '@', '@@foo', '@=1.2.3', '@1', '@^1', '@npm:other@1', '@foo@bar']) {
      await compare(api => api.parseSelector(name + suffix))
    }
  }
  for (const version of ['1.2.3', '1.4.5', '2.0.0', '01.02.03', 'v1.2.3', '1.2.3+build', '1.2.3-beta',
    '0.0.0', '0.3.5', 'bad', '', 'x'.repeat(300), '99999999999999999.2.3', undefined, null]) {
    const inputs = [null, '', undefined, '*', '1', '1.2.3', 'v1.2.3', '^1.2.3', '1.2.3-beta', '>=1 <2',
      '>=1.2 <3', '>=1.0.0 <1.3', '<1 || >=2', '~1.2.0', '1.2.0 - 1.4.5', '^0', 'latest', '=1.2.3']
    for (const a of inputs) {
      for (const b of inputs) {
        await compare(api => {
          const rules = [spec(a), { name: 'q', spec: '1.2.3' }, spec(b), spec(null)]
          const chosen = api.matchSelector(rules, { name: 'p', version })
          return [chosen, rules.indexOf(chosen)]
        })
      }
    }
  }
  for (const a of [null, '', '^1', '1.2.3', 'bad']) {
    for (const b of [undefined, '*', '1.2.3', '>=1.0.0 <1.3']) {
      await compare((api, effects) => {
        const entry = (name, raw) => ({
          get name () { effects.push('name', name); return name },
          get spec () { effects.push('spec', raw); return raw },
        })
        const list = [entry('p', a), entry('q', '2.3.4'), entry('p', b)]
        return list.indexOf(api.matchSelector(list, { name: 'p', version: '1.2.3' }))
      })
    }
  }

  const multiple = [child('p', '1.2.3'), child('p', '1.4.5'), child('q', '2.0.1')]
  const samples = [
    ...[undefined, null, {}, { p: 'one' }, { 'p@1': 'one' }, { p: 'inner/two', q: 'inner/two' },
      { p: 'one', 'p@^1': 'inner/two', 'p@1.2.3': 'empty' },
      { 'p@>=1.2 <2': 'one', 'p@>=1 <1.3': 'inner/two' },
      { q: 'unread', p: 'one', x: 'missing' }, { '@s/p@2': 'one' },
      { 'x@1': 'one', 'x@2': 'missing', 'z@1': '../unused', p: 'one' },
      { q: 'one', p: false }, { p: 'inner/../one' },
    ].flatMap(rules => [[], multiple, [child('p', '1.2.3')]].map(nodes => [rules, nodes])),
    ...['../escape', '', '.', 'inner', 'inner/no', '..hidden', '/never', 'one', 1, null]
      .map(file => [{ p: file }, [child('p', '1.2.3')]]),
    ...['', '*', 'latest', '^1', 'npm:real@1', 'a/b', 'git://host/repo', 'https://a/b', 'file:../p', 'bad tag']
      .map(rule => [{ p: 'one' }, [child('p', '1.2.3', { edgesIn: [{ spec: rule }] })]]),
    ...[{}, { isWorkspace: true }, { isWorkspace: true, package: { patchedDependencies: { x: 'one' } } },
      { isProjectRoot: true }, { patched: true }, { patched: { path: 'obsolete' } }]
      .map(fields => [{ p: 'one' }, [child('p', '1.2.3'), child('q', '2.0.0', fields)]]),
  ]
  for (const [rules, nodes] of samples) {
    for (const options of [{}, { allowUnusedPatches: true }, { rm: ['x', 'z'] }, { rm: ['p', 'q', 'x'] }]) {
      await compare(runTree(rules, nodes, options))
    }
  }

  // All fixtures are in this temporary project. No reference operation
  // follows a user-controlled link or opens a file outside the fixture.
  writeFileSync(path + '/original', 'same project')
  symlinkSync('original', path + '/symlink')
  linkSync(path + '/original', path + '/hardlink')
  symlinkSync('inner', path + '/dirlink')
  for (const file of ['symlink', 'hardlink', 'dirlink/two']) {
    const { js, candidate } = await contrast(runTree({ p: file }, [child('p', '1.2.3')]))
    assert.equal(js.state.promise, true)
    assert.equal(js.effects[0][2][0].patched.path, file)
    assert.equal(candidate.state.error.properties[1][0][3][1], 'EPATCHUNSAFE')
  }
  writeFileSync(path + '/huge', '')
  truncateSync(path + '/huge', 64 * 1024 * 1024 + 1)
  for (const file of ['huge', 'zero\0tail']) {
    const { state } = await protect(runTree({ p: file }, [child('p', '1.2.3')]))
    assert.equal(state.error.properties[1][0][3][1], 'EPATCHUNSAFE')
  }
  assert.equal(readFileSync(path + '/original', 'utf8'), 'same project')
  for (const bad of [[], null, ['parse', 1], ['notices', [2], []], ['unused', [], [{}], true],
    ['choose', 'p', '1', [1]], ['path', '', null]]) {
    const { state } = await protect(() => call('arb.patches', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-patches', 'patched-dependencies', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
