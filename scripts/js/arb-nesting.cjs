'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const nesting = require('../../workspaces/arborist/lib/deepest-nesting-target.js')

const target = (rows, name = 'p', fail = -1) => (api, effects) => {
  const see = (index, key, value) => {
    effects.push([index, key])
    if (effects.length === fail) {
      throw Object.assign(new Error(key), { index })
    }
    return value
  }
  const nodes = rows.map(([project, parent, global, edge], index) => ({
    get isProjectRoot () { return see(index, 'project', project) },
    get resolveParent () { return see(index, 'parent', parent) },
    get globalTop () { return see(index, 'globalTop', global) },
    get edgesOut () {
      return see(index, 'out', {
        get (key) {
          assert.equal(key, name)
          return see(index, 'get', edge === null ? null : {
            get peer () { return see(index, 'peer', edge) },
          })
        },
      })
    },
  }))
  const start = {
    * ancestry () {
      try {
        for (const [index, n] of nodes.entries()) {
          yield see(index, 'yield', n)
        }
      } finally {
        effects.push('closed')
      }
    },
  }
  const result = api(start, name)
  assert(result === undefined || nodes.includes(result))
  return [result === undefined, nodes.indexOf(result)]
}

const tests = async (compare, protect) => {
  const peer = [false, {}, false, true]
  const root = [true, null, false, true]
  for (const project of [undefined, false, true, 'root']) {
    for (const parent of [null, undefined, 0, {}, 'parent']) {
      for (const global of [0, false, true, 1]) {
        for (const edge of [null, false, true, undefined, 0, '', 'optional', {}]) {
          for (const depth of [0, 1, 3, 10]) {
            const rows = Array(depth).fill(peer).concat([[project, parent, global, edge], root])
            await compare(target(rows))
          }
        }
      }
    }
  }
  for (const name of ['p', '', 'a/b', Symbol('name'), {}, undefined, null]) {
    for (const depth of [0, 1, 2, 7, 64]) {
      await compare(target(Array(depth).fill(peer), name))
      await compare(target(Array(depth).fill(peer).concat([root]), name))
    }
  }
  for (let fail = 1; fail <= 16; fail++) {
    const result = await compare(target([peer, peer, root], 'x', fail))
    assert(result.state.error)
    assert.equal(result.effects.at(-1), 'closed')
  }
  await compare(fn => fn(null, 'a'))
  await compare(fn => fn({ ancestry: () => [null] }, 'a'))
  for (const data of [[], {}, 1, false]) {
    const { state } = await protect(() => call('arb.nesting', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-nesting', 'deepest-nesting-target', nesting, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
