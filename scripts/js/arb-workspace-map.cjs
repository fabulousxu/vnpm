'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const api = require('../../workspaces/arb-workspace-map.cjs')

const paths = ['w/a', 'w/b', 'w/c', 'w/b/node_modules/a', 'libs/@org/tool', 'libs/@org/core', 'shared',
  'node_modules/x', 'w/.ignored', 'w/nested/a', 'w/nested/b', 'w/nested', 'w', 'w/node_modules', '中文/二']
const patterns = ['w/*', './libs/**', '**', '*/a', '!w/**', '!w/nested/*', '/w/nested/a',
  '!!/w/b', '!w/b', 'w/{b,c}', 'libs/@org/*', 'w/!(a)', 'w/[a-c]', 'w/**/a', '中文/*', '']
const select = (list, reverse, named, wrapped) => (impl, effects) => {
  const packages = { '': { name: 'root', workspaces: wrapped ? { packages: list } : list } }
  for (const key of reverse ? paths.slice().reverse() : paths) {
    const name = named ? 'pkg-' + key.split('/').pop() : undefined
    packages[key] = { get name () { effects.push(key); return name } }
  }
  const opts = { cwd: '/p', lockfile: { packages } }
  const members = impl.virtual(opts)
  assert(members instanceof Map)
  return [...members]
}

const tests = async (compare, protect) => {
  for (let i = 0; i < patterns.length; ++i) {
    for (let j = 0; j < patterns.length; ++j) {
      for (let k = 0; k < patterns.length; ++k) {
        const row = await compare(select([patterns[i], patterns[j], patterns[k]], i & 1, j & 1, k & 1))
        assert.equal(row.state.error, undefined)
      }
    }
  }
  for (const list of [[], ['w/**', '!w/*', '!w/b', 'w/b'], ['**', '!w/b', '!w/b', 'w/b'],
    ['w/*', '!w/b', 'w/a', 'w/*'], ['!!w/*', '!!!w/b', '!!w/b'], ['!w/*', 'libs/*', 'w/*']]) {
    for (let mask = 0; mask < 8; ++mask) {
      await compare(select(list, mask & 1, mask & 2, mask & 4))
    }
  }
  for (const workspaces of [null, false, 1, {}, '', [null], [1], ['x', false], { packages: 0 }]) {
    await compare(impl => [...impl.virtual({ lockfile: { packages: { '': { workspaces } } } })])
  }
  for (const opts of [undefined, null, {}, { lockfile: {} }, { lockfile: { packages: null } }]) {
    await compare(impl => {
      const input = structuredClone(opts)
      return [[...impl.virtual(input)], input]
    })
  }
  for (const input of [[], {}, true, ['patterns', {}], ['include', [null]], ['include', [['a', 1]]],
    ['order', [[1]], []], ['order', [[]], [{}]], ['order', [1], []]]) {
    const { state } = await protect(() => call('arb.workspaceMap', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-workspace-map', 'workspaces', api, tests, old('@npmcli/map-workspaces'))
  .catch(error => { console.error(error); process.exitCode = 1 })
