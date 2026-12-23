'use strict'

// test/arborist/build-ideal-tree.js. Run the complete dependency queue,
// including links, nested peers, shared descendants, and retries, then
// compare before changing flags or pruning failed optional dependencies.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { files, graph, write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { DepsQueue } = require('../../workspaces/arb-ideal-queue.cjs')
const build = require('../../workspaces/arb-ideal-build.cjs')
const current = require('../../workspaces/arborist/lib/index.js')
const original = old('@npmcli/arborist')
const pacote = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))('pacote')
const project = { name: 'project', version: '1.0.0' }
const local = { name: 'local', version: '1.0.0', dependencies: { q: '^2' } }
const path = write(resolve('fixture'), {
  'package.json': JSON.stringify(project),
  'package-lock.json': JSON.stringify({ ...project, lockfileVersion: 3, packages: { '': project } }),
  local: { 'package.json': JSON.stringify(local) },
})

const sample = (strategy, mask) => async (api, effects) => {
  const before = files(path)
  const Api = api === original ? original : current
  const options = { path, offline: true, ignoreExtension: true,
    force: !!(mask & 1), preferDedupe: !!(mask & 2), legacyPeerDeps: !!(mask & 4),
    installLinks: !!(mask & 8), follow: !!(mask & 16), strictPeerDeps: !!(mask & 32),
    installStrategy: strategy, save: !!(mask & 64) }
  const arb = new Api(options)
  const state = {
    requests: new Set(), depsQueue: new DepsQueue(), depsSeen: new Set(),
    peerSetSource: new WeakMap(), virtualRoots: new Map(), loadFailures: new Set(),
    linkNodes: new Set(), manifests: new Map(), strategy, follow: options.follow,
    strictPeerDeps: options.strictPeerDeps,
    async manifest (spec, opts) {
      const { name, raw, rawSpec } = spec
      effects.push(['read', raw, opts.fullMetadata, opts._isRoot])
      if (name === 'x') {
        return { name, version: '1.0.0', dependencies: { q: '^1' }, peerDependencies: { p: '^1' } }
      }
      if (name === 'y') {
        return { name, version: '2.0.0', dependencies: { q: '^2' },
          optionalDependencies: { missing: '*' }, peerDependencies: { p: mask & 64 ? '^2' : '^1' } }
      }
      if (name === 'missing') {
        throw Object.assign(new Error('missing fixture'), { code: 'ENOENT' })
      }
      assert(['q', 'p'].includes(name))
      return { name, version: rawSpec === '^1' ? '1.0.0' : '2.0.0' }
    },
  }
  const done = new Error('after queue')
  let started = false
  for (const key of ['addTracker', 'finishTracker']) {
    const originalMethod = arb[key].bind(arb)
    arb[key] = (...args) => {
      if (started) {
        effects.push([key, ...args])
      }
      return originalMethod(...args)
    }
  }
  const clock = (event, key) => {
    if (event === 'start' && key === 'idealTree:buildDeps') {
      started = true
      const tree = arb.idealTree
      tree.package = { ...project, dependencies: { y: '^2', x: '^1', local: 'file:./local' } }
    }
    if (started) {
      effects.push([event, key])
    }
    if (event === 'end' && key === 'idealTree:buildDeps') {
      started = false
      throw done
    }
  }
  const read = pacote.manifest
  pacote.manifest = state.manifest
  process.on('time', clock)
  try {
    let rejected
    try {
      if (api === build) {
        const settings = require('../../workspaces/arb-ideal-settings.cjs')(arb, state, {})
        arb.addTracker('idealTree')
        try {
          await require('../../workspaces/arb-ideal-init.cjs')(arb, state)
          await require('../../workspaces/arb-ideal-extensions.cjs').initialize(arb, state)
          await require('../../workspaces/arb-ideal-inflate.cjs')(arb, state)
          await require('../../workspaces/arb-ideal-requests.cjs')(arb, state, settings)
          await build(arb, state)
        } finally {
          process.emit('time', 'end', 'idealTree')
          arb.finishTracker('idealTree')
        }
      } else {
        await arb.buildIdealTree()
      }
      assert.fail('no end of queue')
    } catch (error) {
      if (error !== done) {
        assert.equal(error.code, 'ERESOLVE')
        rejected = [error.name, error.message, { ...error }]
      } else if (api === build) {
        assert.equal(state.depsQueue.length, 0)
        assert.equal(state.linkNodes.size, 0)
        assert.equal(state.currentDep, null)
      }
    }
    return [rejected, graph(arb.idealTree, Api)]
  } finally {
    process.off('time', clock)
    pacote.manifest = read
    assert.deepEqual(files(path), before)
  }
}
const tests = async (compare, protect) => {
  let complete = 0
  let conflicts = 0
  for (const strategy of ['hoisted', 'shallow', 'nested', 'linked']) {
    for (let mask = 0; mask < 128; mask++) {
      const { state, effects } = await compare(sample(strategy, mask))
      assert(state.value)
      assert(effects.some(([type, key]) => type === 'start' && key === 'idealTree:#root'))
      if (effects.some(([type, key]) => type === 'end' && key === 'idealTree:buildDeps')) {
        assert(effects.some(([type, key]) => type === 'read' && key === 'missing@*'))
        complete++
      } else {
        conflicts++
      }
    }
  }
  assert(complete > 0)
  assert(conflicts > 0)
  assert.equal(complete + conflicts, 512)
  assert.equal(complete, 448)
  assert.equal(conflicts, 64)
  for (const arg of [1, true, false, [], {}, ['open'], [null]]) {
    const { state } = await protect(() => call('arb.idealBuild', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-build', 'ideal-build', build, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
