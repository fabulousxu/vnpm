'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { record, sample, source } = require('./arb-isolated-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const graph = require('../../workspaces/arb-isolated-graph.cjs')

// The getter may publish a different link between the isLink,
// resolved and target reads. Keep each read and exception observable.
const liveTarget = (root, trace, { edgeName, failure, change, spelling }) => {
  if (spelling) {
    for (const field of ['bundledDependencies', 'bundleDependencies']) {
      Object.defineProperty(root.package, field, {
        enumerable: true,
        get () {
          trace.push(['bundles', field])
          if (spelling === 'both') {
            return [field === 'bundledDependencies' ? 'workspace' : 'b']
          }
          return spelling === field ? ['b'] : undefined
        },
      })
    }
  }
  const edge = root.edgesOut.get(edgeName)
  const value = edge.to
  const alternate = { ...value, resolved: 'https://registry.invalid/package.tgz' }
  let reads = 0
  Object.defineProperty(edge, 'to', {
    get () {
      trace.push(['to', edgeName, ++reads])
      if (reads === failure) {
        throw new Error('edge target ' + reads)
      }
      return reads === change ? alternate : value
    },
  })
}

const trial = (mask, omit, mode = {}) => async (Api, trace) => {
  const original = Api === source
  const arb = original ? new Api() : {}
  const state = graph.create()
  arb.idealTree = sample(trace, mask, mode)
  if (mode.edgeName) {
    liveTarget(arb.idealTree, trace, mode)
  }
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
  for (const edgeName of ['elsewhere', 'workspace', 'alias', 'b']) {
    for (const spelling of [null, 'bundleDependencies', 'bundledDependencies', 'both']) {
      const mode = { edgeName, spelling }
      const { state, effects } = await compare(trial(0, [], mode))
      assert(!state.error)
      const count = effects.filter(row => row[0] === 'to').length
      assert(count > 0)
      if (edgeName === 'elsewhere' && !spelling) {
        assert.equal(count, 9)
      }
      for (let failure = 1; failure <= 10; ++failure) {
        const { state } = await compare(trial(0, [], { ...mode, failure }))
        assert.equal(state.error?.message, failure <= count ? 'edge target ' + failure : undefined)
      }
      const switched = await compare(trial(0, [], { ...mode, change: count - 1 }))
      assert(!switched.state.error)
      if (edgeName === 'elsewhere') {
        assert.notDeepEqual(switched.effects, effects)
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
