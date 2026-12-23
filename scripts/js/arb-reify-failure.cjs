'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { graph } = require('./arb-graph.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist')
const original = old('@npmcli/arborist')
const trash = Symbol.for('trashList')
const payload = Symbol.for('bundledPayloadPaths')
const add = Symbol.for('addNodeToTrashList')
const handle = Symbol.for('handleOptionalFailure')

const trial = (mask, kind, optional) => async (Api, effects) => {
  const arb = new Api({ offline: true })
  const edges = [[0, 1], [1, 2], [2, 0], [3, 2], [0, 2], [3, 1]].map(([a, b], i) =>
    [a, b, { optional: !!(mask & (1 << i)) }])
  const { nodes } = graph(4, edges, effects, { observe: true })
  for (const [i, node] of nodes.entries()) {
    let inert = !!(mask & 64) && i === 3
    Object.defineProperties(node, {
      inert: {
        get () { effects.push(['inert', i]); return inert },
        set (flag) { effects.push(['set', i, flag]); inert = flag },
      },
      path: { get () { effects.push(['path', i]); return '/tree/' + i } },
      binPaths: { get () { effects.push(['bins', i]); return ['/tree/.bin/' + i, '/tree/.bin/same'] } },
    })
  }
  const entry = nodes[1]
  Object.defineProperty(entry, 'optional', { get () { effects.push('optional'); return optional } })
  const codes = [null, 7, 'EFAIL', 'EPATCH', 'EPATCHFAILED', 'EPATCHINTEGRITY', 'EPAT', 'epatch']
  const error = kind === -1 ? null : {
    get code () {
      effects.push('code')
      return codes[kind]
    },
  }
  const task = kind === -2 ? Promise.resolve('other') : Promise.reject(error)
  const before = arb[trash]
  const result = arb[handle](entry, task)
  effects.push(['immediate', [...before]])
  assert(result instanceof Promise)
  const settled = await result.then(node => {
    assert.equal(node, entry)
    return 'fulfilled'
  }, reason => {
    assert.equal(reason, error)
    return 'rejected'
  })
  assert.equal(arb[trash], before)
  assert.equal(arb[payload].size, 0)
  if (settled === 'rejected' || kind === -2) {
    assert.equal(before.size, 0)
    assert(!effects.some(e => e[0] === 'set'))
  }
  return { settled, paths: [...before], inert: nodes.map(n => n.inert) }
}

const mark = (flag, name, files) => (Api, effects) => {
  const arb = new Api({ offline: true })
  const other = new Api({ offline: true })
  assert.notEqual(arb[trash], other[trash])
  assert.notEqual(arb[payload], other[payload])
  const node = {
    get path () { effects.push('path'); return '/tree/node_modules/' + name },
    get binPaths () { effects.push('binPaths'); return files },
  }
  const a = arb[add](node, flag)
  const step = [...arb[trash]]
  const b = arb[add](node)
  assert.equal(other[trash].size, 0)
  return [a, b, step, [...arb[trash]]]
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 128; ++mask) {
    for (let kind = -2; kind < 8; ++kind) {
      for (const optional of [false, true]) {
        const { state, effects } = await compare(trial(mask, kind, optional))
        assert(!state.error)
        const failed = kind !== -2 && (!optional || [3, 4, 5].includes(kind))
        assert.equal(state.value[1][0][3][1], failed ? 'rejected' : 'fulfilled')
        if (!optional) {
          assert(!effects.includes('code'))
        }
      }
    }
  }
  for (const retire of [undefined, null, false, true]) {
    for (const name of ['a', '@scope/pkg', '空 格']) {
      for (const files of [[], ['/tree/.bin/a'], ['/x/a', '/x/a', '/x/b'], null]) {
        const { state } = await compare(mark(retire, name, files))
        assert.equal(!!state.error, files === null)
      }
    }
  }
  for (const input of [false, 1, '', {}, [], ['optional']]) {
    const { state } = await protect(() => call('arb.reifyFailure', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-failure', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
