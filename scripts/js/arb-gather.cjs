'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { bits, edges, graph } = require('./arb-graph.cjs')
const gather = require('../../workspaces/arborist/lib/gather-dep-set.js')
const { call } = require('../../workspaces/arb-client.cjs')

// Independent finite check: take the intersection of every outgoing-closed
// superset, then the union of every incoming-closed subset within it.
const largest = (starts, arcs) => {
  const masks = Array.from({ length: 8 }, (_, i) => i)
  const closed = (mask, a, b) => arcs.every(e => !(mask & (1 << e[a])) || mask & (1 << e[b]))
  const reachable = masks.filter(m => (m & starts) === starts && closed(m, 0, 1))
    .reduce((a, b) => a & b)
  return masks.filter(m => !(m & ~reachable) && closed(m, 1, 0)).reduce((a, b) => a | b)
}

const sample = (count, inputs, arcs, options = {}) => (fn, effects) => {
  const g = graph(count, arcs, effects, options)
  const seeds = inputs.map(i => g.nodes[i])
  let calls = 0
  const selected = fn(seeds, edge => {
    assert.equal(edge, g.table[edge.index])
    g.event('filter', edge.index)
    calls++
    return options.filter ? options.filter(edge, g, calls) : true
  })
  assert.deepEqual(seeds, inputs.map(i => g.nodes[i]))
  const result = g.identify(selected)
  if (options.expect !== undefined) {
    assert.equal(result.reduce((m, i) => m | (1 << i), 0), options.expect)
  }
  return result
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 512; mask++) {
    const arcs = edges(3, mask)
    for (let start = 0; start < 8; start++) {
      await compare(sample(3, bits(3, start), arcs, { expect: largest(start, arcs) }))
    }
  }
  // This orientation requires another complete pass after each removal.
  for (const n of [1, 2, 5, 31, 64]) {
    const arcs = Array.from({ length: n }, (_, i) => [i + 1, i])
    const starts = arcs.map((_, i) => i)
    await compare(sample(n + 1, starts, arcs, { expect: 0 }))
    await compare(sample(n + 1, starts.reverse(), arcs, { expect: 0 }))
  }
  const arcs = [[0, 1], [1, 2], [2, 0], [0, 1], [2, null], [3, 2], [4, 1], [4, 3]]
  for (const filter of [
    () => false, () => true, e => e.index % 3, (e, g, c) => c % 3,
    (e, g, c) => {
      if (c === 1) {
        Object.defineProperty(e, 'to', { value: g.nodes[3] })
      }
      return true
    },
    (e, g, c) => {
      if (c === 1) {
        g.outgoing[1].delete(1)
        g.incoming[1].add(g.table[7])
      }
      return c !== 2
    },
  ]) {
    for (const starts of [[0], [1, 0, 1], [0, 3], [2, 2], [1, 2, 3, 4, 0]]) {
      await compare(sample(5, starts, arcs, { observe: true, filter }))
    }
  }
  for (let fail = 1; fail <= 36; fail++) {
    await compare(sample(5, [0], arcs, { observe: true, fail }))
  }
  for (const input of [null, undefined, [null], [{}], [undefined]]) {
    await compare(fn => fn(input))
  }
  for (const data of [null, [], ['wave', 0, [2]], ['wave', 0, [0]], ['wave', -1, []],
    ['wave', 1, [1.5]], ['wave', 4294967296, []], ['prune', [], [null]],
    ['prune', [1, 1], []], ['prune', [0], []], ['prune', [2, 1], []],
    ['prune', [1], [[2, 0]]], ['prune', [1], [[1, 1]]], ['prune', [1, 2], [[2, 0], [1, 2]]],
    ['prune', ['x'], []], ['prune', [1], [[1, null]]]]) {
    const { state } = await protect(() => call('arb.gather', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-gather', 'gather-dep-set', gather, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
