'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { graph } = require('./arb-graph.cjs')
const optional = require('../../workspaces/arborist/lib/optional-set.js')
const { call } = require('../../workspaces/arb-client.cjs')

const masks = Array.from({ length: 8 }, (_, i) => i)
const has = (mask, i) => !!(mask & (1 << i))
const smallest = rule => masks.filter(rule).reduce((a, b) => a & b)
const largest = rule => masks.filter(rule).reduce((a, b) => a | b)
const expected = (arcs, failed, inert) => {
  const seeds = smallest(m => has(m, failed) &&
    arcs.every(([s, d, e]) => !has(m, d) || e.optional || has(m, s)))
  const live = arcs.filter(([s, d]) => !has(seeds, d) && !has(inert, s))
  const reach = smallest(m => (m & seeds) === seeds &&
    live.every(([s, d]) => !has(m, s) || has(m, d)))
  return largest(m => !(m & ~reach) && live.every(([s, d]) => !has(m, d) || has(m, s)))
}

const sample = (n, arcs, failed, opts) => (fn, effects) => {
  const { nodes, identify } = graph(n, arcs, effects, opts)
  const result = identify(fn(nodes[failed]))
  if (opts.check) {
    assert.equal(result.reduce((m, i) => m | (1 << i), 0), expected(arcs, failed, opts.inert))
  }
  return result
}

const tests = async (compare, protect) => {
  for (let code = 0; code < 729; code++) {
    let state = code
    const arcs = []
    for (const i of [0, 1, 2]) {
      for (const j of [0, 1, 2]) {
        if (i === j) {
          continue
        }
        const kind = state % 3
        if (kind) {
          arcs.push([i, j, { optional: kind === 2 }])
        }
        state = Math.floor(state / 3)
      }
    }
    for (const failed of [0, 1, 2]) {
      for (const inert of [0, 1 << ((failed + 1) % 3), 7]) {
        await compare(sample(3, arcs, failed, { check: true, inert }))
      }
    }
  }
  const flag = { optional: true }
  const shared = [[0, 1, flag], [0, 2, flag], [1, 3], [2, 3], [1, 4], [3, 5], [5, 3]]
  const cycles = [[0, 0], [0, 1, flag], [1, 2], [2, 1], [2, 3], [3, 2, flag],
    [3, 4], [3, 5, flag], [1, null], [null, 5, flag]]
  for (const arcs of [shared, cycles]) {
    for (let i = 0; i < 6; i++) {
      for (const inert of [0, 1, 2, 4, 8, 16, 32, 63]) {
        await compare(sample(6, arcs, i, { inert, observe: true }))
      }
    }
    for (let fail = 1; fail <= 48; fail++) {
      await compare(sample(6, arcs, 1, { observe: true, fail }))
    }
  }
  for (const invalid of [null, {}, 1, undefined]) {
    await compare(fn => fn(invalid))
  }
  for (const data of [[], 'x', 1, true]) {
    const { state } = await protect(() => call('arb.optional', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-optional', 'optional-set', optional, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
