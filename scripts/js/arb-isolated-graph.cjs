'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { record, sample, source } = require('./arb-isolated-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const graph = require('../../workspaces/arb-isolated-graph.cjs')

const trial = (mask, omit, mode = {}) => async (Api, trace) => {
  const original = Api === source
  const arb = original ? new Api() : {}
  const state = graph.create()
  arb.idealTree = sample(trace, mask, mode)
  arb.options = { omit }
  const ids = new Map()
  const collect = () => original ? arb.makeIdealGraph() : graph.collect(arb, state)
  const run = async () => {
    try {
      const pending = collect()
      assert(pending instanceof Promise)
      trace.push(record(arb, original, ids))
      assert.equal(await pending, undefined)
    } finally {
      trace.push(record(arb, original, ids))
    }
  }
  await run()
  assert.equal(arb.idealGraph.root, arb.idealGraph)
  if (mode.repeat) {
    arb.options.omit = []
    await run()
  }
}

const tests = async (compare, protect) => {
  for (const mode of [
    {}, { section: 'devDependencies', invalid: true }, { section: 'peerDependencies', peerOptional: true },
    { section: 'optionalDependencies', bundles: 'bundledDependencies', repeat: true },
    { unset: true, missing: true }, { fail: true },
  ]) {
    for (let bits = 0; bits < 8; bits++) {
      const omit = ['dev', 'optional', 'peer'].filter((_, i) => bits & (1 << i))
      for (let mask = 0; mask < 64; ++mask) {
        const { state } = await compare(trial(mask, omit, mode))
        assert.equal(state.error?.message, mode.fail ? 'omit observation' : undefined)
      }
    }
  }
  for (const value of [true, false, [], 'skip', {}, 1]) {
    const { state } = await protect(() => call('arb.isolatedGraph', value))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-isolated-graph', 'arborist/isolated-reifier', graph, tests, source)
  .catch(error => { console.error(error); process.exitCode = 1 })
