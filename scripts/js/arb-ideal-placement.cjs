'use strict'

// test/arborist/build-ideal-tree.js. Run exactly the root placement and
// prefetch phase in both builders and observe before the next queue pop.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { files, graph, write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { resolver, collect } = require('../../workspaces/arb-ideal-edge.cjs')
const load = require('../../workspaces/arb-ideal-peers.cjs')
const { DepsQueue } = require('../../workspaces/arb-ideal-queue.cjs')
const { place } = require('../../workspaces/arb-ideal-placement.cjs')
const current = require('../../workspaces/arborist/lib/index.js')
const original = old('@npmcli/arborist')
const pacote = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))('pacote')
const project = { name: 'project', version: '1.0.0' }
const path = write(resolve('fixture'), {
  'package.json': JSON.stringify(project),
  'package-lock.json': JSON.stringify({ ...project, lockfileVersion: 3, packages: { '': project } }),
})
const sample = (strategy, mask) => async (api, effects) => {
  const before = files(path)
  const Api = api === original ? original : current
  const options = { path, offline: true, ignoreExtension: true, force: true,
    preferDedupe: !!(mask & 1), installStrategy: strategy, legacyPeerDeps: !!(mask & 2),
    installLinks: !!(mask & 4), save: !!(mask & 8) }
  const arb = new Api(options)
  const state = {
    depsSeen: new Set(), depsQueue: new DepsQueue(),
    peerSetSource: new WeakMap(), virtualRoots: new Map(), requests: new Set(),
    loadFailures: new Set(), linkNodes: new Set(), manifests: new Map(),
    preferDedupe: options.preferDedupe, strategy, strictPeerDeps: false,
    async manifest (spec, config) {
      effects.push(['read', spec.raw, config._isRoot])
      const name = spec.name
      if ((mask & 16 && name === 'y') || (mask & 32 && name === 'q')) {
        throw Object.assign(new Error('absent fixture'), { code: 'ENOENT' })
      }
      const version = spec.rawSpec === '^1' ? '1.0.0' : '2.0.0'
      if (name === 'x') {
        return { name, version, dependencies: { q: '^1', r: '^2' }, peerDependencies: { p: '^1' } }
      }
      return { name, version, dependencies: name === 'p' ? { s: '^2' } : {} }
    },
  }
  const done = new Error('stop')
  const pkg = { ...project, dependencies: { y: '^2', x: '^1' } }
  const tracker = arb.addTracker.bind(arb)
  arb.addTracker = (...args) => {
    effects.push(['tracker', ...args])
    return tracker(...args)
  }
  const clock = (event, key) => {
    if (key !== 'idealTree:#root') {
      return
    }
    if (event === 'end') {
      throw done
    }
    const root = arb.idealTree
    const meta = root.meta
    meta.checkYarnLock = s => s
    arb.idealTree.package = pkg
    if (mask & 64) {
      new Api.Node({ parent: arb.idealTree, pkg: { name: 'x', version: '2.0.0' } })
    }
  }
  const read = pacote.manifest
  pacote.manifest = state.manifest
  process.on('time', clock)
  try {
    try {
      if (api === place) {
        const settings = require('../../workspaces/arb-ideal-settings.cjs')(arb, state, {})
        arb.addTracker('idealTree')
        await require('../../workspaces/arb-ideal-init.cjs')(arb, state)
        await require('../../workspaces/arb-ideal-extensions.cjs').initialize(arb, state)
        await require('../../workspaces/arb-ideal-inflate.cjs')(arb, state)
        await require('../../workspaces/arb-ideal-requests.cjs')(arb, state, settings)
        const root = arb.idealTree
        root.assertRootOverrides()
        state.depsQueue.push(root)
        process.emit('log', 'silly', 'idealTree', 'buildDeps')
        arb.addTracker('idealTree', root.name, '')
        assert.equal(state.depsQueue.pop(), root)
        process.emit('time', 'start', 'idealTree:#root')
        state.depsSeen.add(root)
        const tasks = await collect(arb, state, root, resolver(arb, state, load))
        await place(arb, state, root, tasks)
        assert.equal(state.mutateTree, true)
        assert.equal(state.depsQueue.length, options.legacyPeerDeps ? 2 : 3)
        assert.equal(state.loadFailures.has(root.children.get('y')), !!(mask & 16))
        process.emit('time', 'end', 'idealTree:#root')
      } else {
        await arb.buildIdealTree()
      }
      assert.fail('no end of root processing')
    } catch (e) {
      assert.equal(e, done)
    }
    const tree = arb.idealTree
    assert(tree.meta instanceof Api.Shrinkwrap)
    return graph(tree, Api)
  } finally {
    process.off('time', clock)
    pacote.manifest = read
    assert.deepEqual(files(path), before)
  }
}
const tests = async (compare, protect) => {
  for (const strategy of ['hoisted', 'shallow', 'nested', 'linked']) {
    for (let mask = 0; mask < 128; mask++) {
      const { state, effects } = await compare(sample(strategy, mask))
      assert(state.value)
      assert(effects.some(([type, key]) => type === 'read' && key === 'q@^1'))
    }
  }
  for (const arg of [0, true, '', [], {}, ['incoming'], [false]]) {
    const { state } = await protect(() => call('arb.idealPlacement', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-placement', 'ideal-placement', place, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
