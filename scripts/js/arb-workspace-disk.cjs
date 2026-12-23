'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { join, resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const api = {
  map: require('../../workspaces/arb-workspace-disk.cjs'),
  Arborist: require('../../workspaces/arborist/lib/index.js'),
}
const original = { map: old('@npmcli/map-workspaces'), Arborist: old('@npmcli/arborist') }
const set = Symbol.for('setWorkspaces')
const cwd = resolve('project')
const patterns = ['pkgs/*', 'pkgs/{a,b}', 'pkgs/a', 'pkgs/blank', '!!pkgs/b', '!pkgs/a', 'modules/**',
  'dup', 'shared', 'bad', 'other/*', 'modules/@org/*', 'modules/@org/x/', 'pkg?', 'missing', '.hidden/*']

const testMap = (workspaces, ignore) => async impl => {
  const opts = { pkg: { workspaces }, ignore, cwd }
  const map = await impl.map(opts)
  assert(map instanceof Map)
  return [opts, [...map]]
}

const testSetter = workspaces => async (impl, effects) => {
  const arb = new impl.Arborist({ path: cwd, packumentCache: {} })
  const before = new Map([['existing', 'path']])
  let current = before
  const node = {
    get path () { effects.push('path'); return cwd },
    get package () { effects.push('package'); return { workspaces } },
    set workspaces (value) { effects.push('set'); current = value },
  }
  try {
    const result = await arb[set](node)
    assert.equal(result, node)
    return [...current]
  } finally {
    effects.push([current === before, [...current]])
  }
}

const tests = async (compare, protect) => {
  for (const [key, value] of [
    ['pkgs/a', {}], ['pkgs/b', { name: 'second' }], ['pkgs/blank', null], ['pkgs/node_modules/d', {}],
    ['pkgs/É', {}], ['pkgs/中', {}], ['pkgs/A0', {}], ['pkgs/a-1', {}], ['dup', { name: 'a' }],
    ['shared', { name: 'second' }], ['bad', 'invalid'], ['modules/@org/x', {}], ['modules/other/n', {}],
    ['modules/node_modules/invisible', {}], ['.hidden/first', {}], ['other/z', { name: '@org/z' }],
  ]) {
    const dir = join(cwd, key)
    fs.mkdirSync(dir, { recursive: true })
    if (value !== null) {
      fs.writeFileSync(join(dir, 'package.json'), value === 'invalid' ? '{' : JSON.stringify(value))
    }
  }
  fs.symlinkSync('pkgs/a', join(cwd, 'link'))
  fs.writeFileSync(join(cwd, 'file'), 'not a folder')
  for (let i = 0; i < patterns.length; ++i) {
    for (let j = 0; j < patterns.length; ++j) {
      const pair = [patterns[i], patterns[j]]
      await compare(testMap(pair))
      await compare(testMap({ packages: pair }, ['pkgs/b']))
      await compare(testSetter(pair))
    }
  }
  for (const item of [undefined, [], null, false, 'text', [1], [null], {}, ['link'], ['link', 'pkgs/a'],
    ['pkgs/*', 'shared', 'dup'], ['pkgs/*', '!pkgs/b', 'pkgs/b'], ['file'], ['pkgs/*', 'pkgs/a']]) {
    await compare(testMap(item))
    await compare(testSetter(item))
  }
  for (const arg of [null, undefined, {}, { pkg: {} }, { pkg: { workspaces: [] } }]) {
    await compare(async impl => {
      const input = structuredClone(arg)
      return [[...await impl.map(input)], input]
    })
  }
  for (const input of [[], {}, false, ['folders', [1]], ['validate', [null]], ['validate', [['x', []]]],
    ['validate', [['x', [null]]]], ['validate', [[false, ['a']]]]]) {
    const { state } = await protect(() => call('arb.workspaceDisk', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-workspace-disk', 'workspace-disk', api, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
