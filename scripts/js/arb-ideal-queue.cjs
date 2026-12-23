'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, write } = require('./arb-tree.cjs')
const native = require('../../workspaces/arb-ideal-queue.cjs')
const Arborist = old('@npmcli/arborist')
const path = write(resolve('fixture'), { 'package.json': '{"name":"test","version":"1.0.0"}' })

const graph = (mask, effects) => {
  const names = ['test', 'a', 'X', 'aa', 'x', 'é', 'e\u0301', '月', 'Z', 'x', '🚀']
  const nodes = names.map((name, id) => ({
    name, package: {}, edgesOut: new Map(),
    get depth () {
      effects.push(['depth', id])
      return mask & 4 ? 0 : (mask * id + id) % 3
    },
    get path () { effects.push(['path', id]); return '/fixture/' + name },
    get root () { effects.push(['pop', id]); return null },
    assertRootOverrides () {},
  }))
  const edge = (from, to, bit) => {
    const n = nodes[from]
    n.edgesOut.set(n.edgesOut.size, {
      get type () {
        effects.push(['type', from, to])
        return mask & bit ? 'peerOptional' : 'prod'
      },
      get to () { effects.push(['to', from, to]); return nodes[to] },
      get valid () { effects.push(['valid', from, to]); return !!(mask & (bit << 1)) },
    })
  }
  for (let i = 0; i < nodes.length; i++) {
    edge(i, (i + 1) % nodes.length, 8 << (i % 6))
    edge(i, -1, 16 << ((i + 3) % 6))
    edge(i, (i * 7 + 2) % nodes.length, 32)
  }
  edge(0, 1, 64)
  edge(0, 0, 128)
  return nodes[0]
}

// Use the same public builder for setup and the same root-only request.
// Let only the selected implementation walk the cyclic input and sort
// the full queue. A detached .root stops processing after each pop,
// before package resolution or IO. Compare all getter calls in order.
const sample = mask => async (api, effects) => {
  const before = files(path)
  const root = graph(mask, effects)
  const state = { requestedTreeMutation: !!(mask & 2) }
  const ready = new Error('drained')
  let seen = 0
  class Probe extends Arborist {
    async loadVirtual () {
      seen++
      if (api === native) {
        state.depsQueue = new api.DepsQueue()
        api.seed(this, state, root)
      }
      const tree = api === Arborist ? root :
        { name: 'test', package: {}, edgesOut: new Map(), assertRootOverrides () {} }
      tree.target = tree
      tree.inventory = new Set()
      tree.meta = { loadedFromDisk: true, originalLockfileVersion: 3,
        npmExtensionHash: null, packageExtensionsHash: null, inferFormattingOptions () {} }
      return tree
    }
  }
  const arb = new Probe({ path, offline: true, ignoreExtension: true, save: !!(mask & 1) })
  const phase = (key, name) => {
    if (key === 'end' && name === 'idealTree:buildDeps') {
      if (api === native) {
        const q = state.depsQueue
        q.push(root)
        q.push(root)
        while (q.length) {
          assert.equal(q.pop().root, null)
        }
        assert.equal(q.pop(), undefined)
      }
      throw ready
    }
  }
  process.on('time', phase)
  try {
    await assert.rejects(arb.buildIdealTree({ rm: mask & 2 ? ['unused'] : [] }), e => e === ready)
    const visits = effects.filter(x => x[0] === 'pop').map(x => x[1])
    assert.equal(seen, 1)
    assert.equal(new Set(visits).size, visits.length)
    return visits
  } finally {
    process.off('time', phase)
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 1024; mask++) {
    await compare(sample(mask))
  }
  for (const input of [true, [], {}, 'problem', 1, ['priority']]) {
    const { state } = await protect(() => call('arb.idealQueue', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-queue', 'ideal-queue', native, tests, Arborist)
  .catch(error => { console.error(error); process.exitCode = 1 })
