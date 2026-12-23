'use strict'

const assert = require('node:assert/strict')
const { join, resolve } = require('node:path')
const { run } = require('./arb-live.cjs')
const { source } = require('./arb-isolated-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const key = require('../../workspaces/arb-isolated-key.cjs')

// Observe the original private key via its public effect, the exact
// physical store location. Supply an already projected graph to exclude
// dependency discovery and keep comparison independent of its implementation.
const location = async node => {
  const base = resolve('project')
  const arb = new source()
  arb.idealTree = { edgesOut: new Map(), fsChildren: new Set() }
  arb.makeIdealGraph = async () => {
    arb.idealGraph = {
      external: [node], workspaces: [], isProjectRoot: true, localLocation: '',
      localPath: base, path: base, package: { name: 'root' }, packageName: 'root',
      localDependencies: [], externalDependencies: [], externalOptionalDependencies: [],
    }
  }
  const root = await arb.createIsolatedTree()
  assert.equal(root.children.size, 1)
  return [...root.children.values()][0].location
}

const sample = (name, mask, trace, fail) => {
  const make = (packageName, version, resolved, patched) => ({
    packageName, version, resolved, patched, dependencies: [],
    package: { name: packageName, version },
  })
  const patch = { integrity: 'sha512-local' }
  const root = make(name, mask & 1 ? '2.0.0-pre+metadata' : undefined, mask & 2 ? null : 'file:./package', mask & 4 && patch)
  const a = make('a', false, undefined, mask & 8 && patch)
  const b = make('@scope/b', '0.0.1', 'file:./a,b')
  const c = make('💡', '3.1.4', 'local')
  const d = make('\ue000', '3.1.4', 'local')
  const tail = make('shared', '1.0.0', 'tree->part')
  const leaf = mask & 16 ? tail : { ...tail }
  root.dependencies = mask & 32 ? [b, a] : [a, b]
  a.dependencies = [c, d, tail]
  b.dependencies = [leaf, leaf]
  if (mask & 64) {
    tail.dependencies = [root, b]
    a.dependencies.push(a)
    c.dependencies = [d]
  }
  if (mask & 128) {
    delete b.dependencies
    root.dependencies.length = 5
    root.dependencies[4] = c
  }
  if (mask & 256) {
    root.dependencies = []
  }
  for (const n of new Set([root, a, b, c, d, tail, leaf])) {
    const list = n.dependencies
    Object.defineProperty(n, 'dependencies', { get () {
      trace.push(n.packageName)
      if (fail && n === c) {
        throw new RangeError('child read')
      }
      return list
    } })
  }
  return root
}

const trial = (name, mask, fail = false) => async (Api, effects) => {
  const node = sample(name, mask, effects, fail)
  if (Api === source) {
    return location(node)
  }
  return join('node_modules', '.store', key(node), 'node_modules', node.packageName)
}

const tests = async (compare, protect) => {
  for (const name of ['x', '@group/sample', '包', 'item.with+chars']) {
    for (let i = 0; i < 272; i++) {
      const { state, effects } = await compare(trial(name, i))
      assert(!state.error)
      assert.equal(effects[0], name)
      assert.equal(state.value[1].endsWith((i & 4 ? '+patch' : '') + '/node_modules/' + name), true)
    }
    for (const mask of [0, 16, 64, 255]) {
      const { state } = await compare(trial(name, mask, true))
      assert.equal(state.error.message, 'child read')
    }
  }
  const item = ['a', '1', '', null, []]
  for (const input of [null, false, [], ['text', []], ['text', [null]], ['text', [item, item]],
    ['text', [['a', '', '', 1, []]]], ['text', [['a', '', '', '', [null]]]],
    ['text', [['a', '', '', '', ['1']]]], ['key', '', '', false, ''], ['key', 'a', '1', true, '?'],
    ['key', 'a', '1', true, Buffer.alloc(17).toString('base64')]]) {
    const { state } = await protect(() => call('arb.isolatedKey', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-isolated-key', 'arborist/isolated-reifier', key, tests, source)
  .catch(error => { console.error(error); process.exitCode = 1 })
