'use strict'

// See test/arborist/build-ideal-tree.js global and named updates.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, write } = require('./arb-tree.cjs')
const native = require('../../workspaces/arb-ideal-updates.cjs')
const original = old('@npmcli/arborist')
const project = { name: 'fixture', version: '1.0.0' }
const entry = { 'package.json': JSON.stringify(project) }
const base = write(resolve('base'), {
  ...entry, 'package-lock.json': JSON.stringify({ ...project, lockfileVersion: 3, packages: { '': project } }),
})
const paths = [
  write(resolve('missing'), {}), write(resolve('empty'), { node_modules: {} }),
  write(resolve('bad'), { node_modules: { '@notdir': 'oops' } }),
  write(resolve('flat'), { node_modules: { a: {}, b: {}, '.a': {}, 'absent\\p': {} } }),
  write(resolve('scopes'), { node_modules: { a: {}, '@s': { p: {}, '.p-100': {}, q: {} }, '@t': { p: {} } } }),
  write(resolve('links'), { a: entry, b: entry, node_modules: {
    a: ['../a'], '@s': { p: ['../../b'], q: ['../../missing'] }, b: [resolve('links/b')], c: {},
  } }),
]

const scenario = (global, mask, path) => async (api, effects) => {
  const before = files(path)
  const arb = new original({ path, global, offline: true, ignoreExtension: true })
  const update = mask & 1 ? true : ['a', 'b', '@s/p', '@s/q', 'c', 'other']
    .filter((_, i) => mask & (2 << i))
  const ready = new Error('take over updates')
  const done = new Error('updates complete')
  const depsQueue = []
  const queue = []
  let tree
  const clock = (event, key) => {
    if (key !== 'idealTree:userRequests') {
      return
    }
    if (event === 'end') {
      throw done
    }
    tree = arb.idealTree.target
    if (global) {
      // A named global loadActual populates dependencies in stat completion
      // order. Give this phase identical ordered input on both sides.
      assert.deepEqual(tree.package.dependencies, {})
      tree.package.dependencies.b = '^2'
      tree.package.dependencies.keep = '1.0.0'
      arb[Symbol.for('updateNames')] = update === true ? [] : update
      arb[Symbol.for('updateAll')] = update === true
    }
    const fixtures = Array.from({ length: 24 }, (_, i) => {
      const name = ['a', 'b', '@s/p', '@s/q', 'c', 'd'][i % 6]
      const from = { name: 'owner', location: 'owner/' + i }
      const other = { name: 'sibling', location: 'owner/' + (23 - i) }
      return {
        get name () { effects.push(['name', i]); return name },
        get isTop () { effects.push(['top', i]); return i >= 12 },
        get inDepBundle () { effects.push(['bundled', i]); return i >= 6 },
        get edgesIn () {
          effects.push(['edges', i])
          queue.push(from, other)
          return [{ from }, { from: other }]
        },
      }
    })
    if (!global) {
      Object.defineProperty(tree, 'inventory', { value: fixtures })
    }
    arb.addTracker = (...args) => { effects.push(['tracker', ...args]) }
    if (api === native) {
      throw ready
    }
  }
  process.on('time', clock)
  try {
    let requested
    try {
      await arb.buildIdealTree({ update: global || update })
      assert.fail('missing end of update requests')
    } catch (error) {
      if (api === native) {
        assert.equal(error, ready)
        requested = api.queue(arb, { depsQueue }) ? await api.globals(arb, tree) : []
        assert.equal(depsQueue.length, queue.length)
        for (const [i, from] of depsQueue.entries()) {
          assert.equal(from, queue[i])
        }
        if (global) {
          tree.package = tree.package
        }
        requested = requested.map(name => tree.edgesOut.get(name))
      } else {
        assert.equal(error, done)
        requested = [...arb.explicitRequests]
      }
    }
    return [tree.package, requested.map(edge => [edge.name, edge.rawSpec, edge.from === tree,
      tree.edgesOut.get(edge.name) === edge])]
  } finally {
    process.off('time', clock)
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 128; mask += 2) {
    const { state } = await compare(scenario(false, mask, base))
    assert(state.value)
  }
  for (const path of paths) {
    for (let i = 0; i <= 64; i++) {
      const { state } = await compare(scenario(true, i === 64 ? 1 : i * 2, path))
      assert(state.value)
    }
  }
  for (const input of [false, 0, {}, 'file', [null], [1], ['x', 'y']]) {
    const { state } = await protect(() => call('arb.idealUpdates', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-updates', 'ideal-updates', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
