'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const calc = require('../../workspaces/arborist/lib/calc-dep-flags.js')
const fields = ['extraneous', 'dev', 'optional', 'devOptional', 'peer']

const sample = (words, edges, opts = {}) => (fn, effects) => {
  const flags = words.slice()
  const mark = (...data) => {
    effects.push(data)
    if (effects.length === opts.fail) {
      throw Object.assign(new Error('stop'), { data })
    }
  }
  const view = (obj, name, key, read, set) => Object.defineProperty(obj, name, {
    configurable: true,
    get () {
      if (opts.trace) {
        mark('read', key, name)
      }
      return read()
    },
    set,
  })
  const outgoing = words.map(() => new Map())
  const nodes = words.map((_, index) => {
    const node = {}
    for (const [bit, name] of fields.entries()) {
      view(node, name, index, () => !!(flags[index] & (1 << bit)), value => {
        assert.equal(value, false)
        assert(flags[index] & (1 << bit))
        mark('clear', index, name)
        flags[index] &= ~(1 << bit)
      })
    }
    view(node, 'edgesOut', index, () => outgoing[index])
    view(node, 'resolveParent', index, () => nodes[opts.parents?.[index]] ?? null)
    view(node, 'isLink', index, () => Object.hasOwn(opts.links || {}, index))
    view(node, 'target', index, () => nodes[opts.links[index]] ?? null)
    view(node, 'unsetDepFlags', index, () => () => {
      mark('reset', index)
      flags[index] = 0
    })
    return node
  })
  for (const [id, [from, to, mask]] of edges.entries()) {
    const edge = {}
    for (const [bit, field] of ['peer', 'optional', 'dev'].entries()) {
      view(edge, field, 'edge-' + id, () => !!(mask & (1 << bit)))
    }
    view(edge, 'to', 'edge-' + id, () => nodes[to] ?? null)
    outgoing[from].set(id, edge)
  }
  try {
    const result = fn(nodes[0], opts.reset)
    assert.equal(result, undefined)
    if (opts.expected) {
      assert.deepEqual(flags, opts.expected)
    }
    return result
  } finally {
    effects.push(['final', flags])
  }
}

const trim = m => m & 6 ? m & ~8 : m
const tests = async (compare, protect) => {
  for (let src = 0; src < 32; src++) {
    for (let dst = 0; dst < 32; dst++) {
      for (let edge = 0; edge < 8; edge++) {
        const peer = !!(edge & 1)
        const opt = !!(edge & 2)
        const dev = !!(edge & 4)
        const mask = (peer && opt ? 1 : 0) | (dev ? 2 : 0) | (opt ? 4 : 0) |
          (dev || opt || (src & 6) ? 8 : 0) | (peer ? 16 : 0)
        const after = dst & (src | mask)
        const expected = [src, after === dst ? dst : trim(after)]
        await compare(sample([src, dst], [[0, 1, edge]], { reset: false, expected }))
      }
      await compare(sample([src, dst], [], { reset: false, links: { 0: 1 }, expected: [src, trim(src & dst)] }))
    }
  }
  const arcs = [[0, 1, 4], [0, 2, 0], [3, 4, 1], [3, 5, 3], [4, 3, 2], [5, 6, 0],
    [0, 7, 2], [0, null, 1], [3, 0, 0], [6, 2, 0]]
  const links = { 1: 3, 2: 3, 7: null }
  const parents = { 3: 8, 8: 9, 9: 8, 4: 3, 6: 0 }
  for (let i = 0; i < 128; i++) {
    const words = Array.from({ length: 10 }, (_, j) => (i * 17 + j * 9) & 31)
    words[3] = words[4] = words[8] = words[9] = 31
    for (const reset of [true, false, undefined, 0]) {
      await compare(sample(words, arcs, { reset, links, parents, trace: true }))
    }
  }
  for (let fail = 1; fail <= 164; fail++) {
    await compare(sample(Array(10).fill(31), arcs, { links, parents, trace: true, fail }))
  }
  for (const word of [0, 7, 15, 31]) {
    await compare(sample([word], [], { reset: false, links: { 0: 0 }, trace: true }))
    await compare(sample([word, 31, 31], [], { links: { 0: 1, 1: 2, 2: 1 }, trace: true }))
  }
  for (const input of [null, {}, undefined, { edgesOut: {} }]) {
    await compare(fn => fn(input))
    await compare(fn => fn(input, false))
  }
  for (const data of [0, [], {}, '']) {
    const { state } = await protect(() => call('arb.flags', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-flags', 'calc-dep-flags', calc, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
