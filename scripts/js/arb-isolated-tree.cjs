'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { sample, record } = require('./arb-isolated-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, write } = require('./arb-tree.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')

// Traverse own fields, maps, sets and private link targets. One identity
// table spans both the projected graph and its flat inventory.
const capture = (root, arb, reference) => {
  const { getRegistryPackageNames } = reference ? old('@npmcli/arborist/lib/registry-package-name.js')
    : require('../../workspaces/arborist/lib/registry-package-name.js')
  const { IsolatedNode, IsolatedLink } = reference ? old('@npmcli/arborist/lib/isolated-classes.js')
    : require('../../workspaces/arborist/lib/isolated-classes.js')
  const ids = new Map()
  const queue = []
  const ref = x => {
    if (!x || typeof x !== 'object') {
      return [typeof x, x]
    }
    if (!ids.has(x)) {
      ids.set(x, ids.size)
      queue.push(x)
    }
    return ids.get(x)
  }
  const nodes = []
  const result = [ref(root), ref(arb.idealGraph), nodes]
  for (const obj of queue) {
    const fields = Object.keys(obj).map(key => [key, ref(obj[key])])
    const data = [obj.constructor?.name, fields]
    if (obj instanceof Map) {
      data.push(Array.from(obj, ([key, value]) => [ref(key), ref(value)]))
    } else if (obj instanceof Set) {
      data.push(Array.from(obj, ref))
    }
    if (obj instanceof IsolatedNode) {
      const names = getRegistryPackageNames(obj)
      data.push(obj instanceof IsolatedLink, ref(obj.target), names && [...names],
        obj.isRoot, obj.isTop, obj.isLink, obj.isProjectRoot, obj.hasInstallScript)
    }
    nodes.push(data)
  }
  return result
}

const trial = (mask, opts = {}, disk) => async (Api, effects) => {
  const ref = Api === original
  const tree = !disk && sample(effects, mask, opts)
  const path = disk || tree.path
  const config = { path, offline: true, ignoreScripts: true, ignoreExtension: true,
    installStrategy: 'linked', omit: opts.omit || [] }
  const arb = new Api(config)
  const before = disk && files(path)
  const time = (...values) => effects.push(['time', ...values])
  process.on('time', time)
  try {
    if (disk) {
      arb.idealTree = opts.ideal ? await arb.buildIdealTree() : await arb.loadActual()
    } else {
      arb.idealTree = tree
      const pkg = tree.edgesOut.get('alias')?.to?.package
      if (pkg) {
        pkg.bin = mask & 1 ? { sample: 'cli' } : ['cli', 'lib/other']
      }
      if (opts.shared) {
        const item = tree.edgesOut.get('b').to
        const another = { ...item, location: 'extra', edgesOut: new Map(item.edgesOut) }
        another.target = another
        tree.edgesOut.set('other', { name: 'other', to: another })
      }
      if (opts.duplicate) {
        const b = tree.edgesOut.get('b').to
        b.edgesOut.set('duplicate', { from: b, to: b })
        b.edgesOut.set('absent', { from: b })
        tree.package.bundleDependencies = ['b']
      }
    }
    const initial = arb.idealTree
    if (opts.prior) {
      assert.equal(await arb.makeIdealGraph(), undefined)
      effects.push(record(arb, ref))
    }
    const result = arb.createIsolatedTree()
    assert(result instanceof Promise)
    const root = await result
    assert.equal(arb.idealTree, initial)
    assert.equal(root.root, root)
    assert.equal(root.inventory.get(''), root)
    const first = capture(root, arb, ref)
    if (opts.repeat) {
      const second = await arb.createIsolatedTree()
      assert.notEqual(root, second)
      effects.push(capture(second, arb, ref))
    }
    return first
  } finally {
    process.off('time', time)
    if (disk) {
      assert.deepEqual(files(path), before)
    }
  }
}

const tests = async (compare, protect) => {
  for (const opts of [
    {}, { omit: ['optional', 'dev'] }, { omit: ['peer'], peerOptional: true, prior: true },
    { unset: true, missing: true, repeat: true }, { duplicate: true }, { shared: true, repeat: true },
  ]) {
    for (let i = 0; i < 64; i++) {
      const { state } = await compare(trial(i, opts))
      assert(!state.error)
    }
  }
  for (const mask of [0, 1, 30, 63]) {
    const { state } = await compare(trial(mask, { fail: true }))
    assert.equal(state.error.message, 'omit observation')
  }
  const pkg = { name: 'leaf', version: '1.0.1', bin: 'cli' }
  let seq = 0
  for (const ideal of [true, false]) {
    for (const workspace of [true, false]) {
      for (const declared of [true, false]) {
        const root = { name: 'tree', version: '1.0.0' }
        if (declared) {
          root.dependencies = { leaf: workspace ? '1.0.1' : 'file:./leaf' }
        }
        if (workspace) {
          root.workspaces = ['leaf']
        }
        const path = write(resolve('test-' + ++seq), {
          'package.json': JSON.stringify(root),
          leaf: { 'package.json': JSON.stringify(pkg) },
          node_modules: { leaf: ['../leaf'] },
        })
        const { state } = await compare(trial(0, { ideal }, path))
        assert(!state.error)
      }
    }
  }
  for (const args of [false, {}, 1, [], ['member'], ['member', 1, 'a', 'b'], ['store', null, 'a']]) {
    const { state } = await protect(() => call('arb.isolatedTree', args))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-isolated-tree', 'arborist/isolated-reifier', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
