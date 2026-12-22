'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { graph, bits } = require('./arb-graph.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const peerSets = require('../../workspaces/arborist/lib/peer-entry-sets.js')

const has = (mask, i) => !!(mask & (1 << i))

// Enumerate all subsets to find directed peer closure independently.
// This does not rely on the undirected walk used to select candidates.
const oracle = (arcs, focus, top) => {
  const peer = arcs.filter(([, , e]) => e.valid !== false && e.peer)
  const group = i => Array.from({ length: 16 }, (_, k) => k).filter(m => has(m, i) &&
    peer.every(([s, d]) => !has(m, s) || has(m, d))).reduce((a, b) => a & b)
  const result = []
  for (const [index, [from, to, e]] of arcs.entries()) {
    if (e.valid === false || (e.peer && !has(top, from))) {
      continue
    }
    const reached = group(to)
    if (has(reached, focus)) {
      result.push([index, bits(4, reached)])
    }
  }
  return result
}

const sample = (n, arcs, focus, options) => (api, effects) => {
  const { nodes, table, identify } = graph(n, arcs, effects, options)
  const entries = api(nodes[focus])
  assert.equal(Object.getPrototypeOf(entries), Map.prototype)
  assert.equal(new Set(entries.values()).size, entries.size)
  const out = [...entries].map(([edge, group]) => {
    const i = table.indexOf(edge)
    assert(i >= 0 && group.has(nodes[focus]))
    return [i, identify(group)]
  })
  if (options.check) {
    const expected = oracle(arcs, focus, options.top)
    const sets = out.map(([i, group]) => [i, group.slice().sort((a, b) => a - b)])
    assert.deepEqual(sets.sort(([a], [b]) => a - b), expected)
  }
  // Original insertion order remains observable in the direct comparison.
  return out
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 4096; mask++) {
    const arcs = [[3, 0, {}], [3, 2, {}]]
    let code = mask
    for (const i of [0, 1, 2]) {
      for (const j of [0, 1, 2]) {
        if (i === j) {
          continue
        }
        const type = code & 3
        if (type) {
          arcs.push([i, j, { peer: type >= 2, valid: type !== 3 }])
        }
        code >>= 2
      }
    }
    for (const focus of [0, 1, 2]) {
      await compare(sample(4, arcs, focus, { top: (mask >> 3) & 7, check: true }))
    }
  }
  const p = { peer: true }
  const bad = { valid: false }
  const arcs = [[0, 1], [0, 1], [0, 2], [1, 3, p], [1, 3, p], [2, 3, p], [3, 4, p],
    [4, 5, p], [5, 4, p], [1, null, p], [1, 1, p], [3, 1, bad], [2, 5, { ...bad, ...p }]]
  for (const top of [0, 1, 2, 4, 16, 63]) {
    for (let focus = 0; focus < 6; focus++) {
      await compare(sample(6, arcs, focus, { top, observe: true }))
    }
  }
  for (let fail = 1; fail <= 100; fail++) {
    await compare(sample(6, arcs, 4, { observe: true, top: 7, fail }))
  }
  for (const input of [null, {}, undefined, { edgesOut: [] }]) {
    await compare(fn => fn(input))
  }
  for (const data of [[], {}, [-1, []], [0, [-1]], [1, [0, 1]], [2, [2, 1]], [2, [2, 2]]]) {
    const { state } = await protect(() => call('arb.peerSets', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-peer-sets', 'peer-entry-sets', peerSets, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
