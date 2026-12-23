'use strict'

// Observe the public builder at the first placement. Only the in-memory
// module boundary in the exported fixture is replaced, before loading the
// builder. No upstream TAP test or upstream source file is modified.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { files, graph, write } = require('./arb-tree.cjs')
const { old } = require('./arb-live.cjs')
const here = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))
const placement = here.resolve('../place-dep.js')
const saved = here(placement)
let intercept
const load = () => {
  here.cache[placement].exports = class {
    constructor (options) { intercept(options) }
  }
  try {
    return old('@npmcli/arborist')
  } finally {
    here.cache[placement].exports = saved
  }
}
const original = load()
const current = require('../../workspaces/arborist/lib/index.js')
const pacote = here('pacote')
const { resolver, collect } = require('../../workspaces/arb-ideal-edge.cjs')
const project = { name: 'project', version: '1.0.0' }
const path = write(resolve('fixture'), {
  'package.json': JSON.stringify(project),
  'package-lock.json': JSON.stringify({ ...project, lockfileVersion: 3, packages: { '': project } }),
})

const sample = ({ pkg, options, setup, manifest, roots = ['x'] }) => async (api, effects) => {
  const before = files(path)
  const native = api !== original
  const Api = native ? current : original
  const arb = new original({ path, offline: true, ignoreExtension: true, ...options, global: false })
  const owner = new Api.Node({ path, pkg: structuredClone({ ...project, ...pkg }) })
  setup?.(Api, owner)
  const state = {
    peerSetSource: new WeakMap(), virtualRoots: new Map(), requests: new Set(),
    loadFailures: new Set(), linkNodes: new Set(), manifests: new Map(),
    strictPeerDeps: !!options.strictPeerDeps,
    async manifest (spec, config) {
      effects.push([spec.raw, spec.type, config.fullMetadata, config._isRoot])
      return manifest(spec)
    },
  }
  const ready = new Error('start')
  const done = new Error('collected')
  let observed
  intercept = ({ dep, edge }) => {
    assert.equal(edge, owner.edgesOut.get(edge.name))
    assert.equal(dep.parent.children.get(dep.name), dep)
    const root = dep.root
    if (native) {
      assert.equal(state.peerSetSource.get(dep), root.sourceReference)
    }
    observed = [edge.name, dep.name, dep.version, dep instanceof Api.Node, root.sourceReference === owner,
      graph(root, Api), graph(owner, Api),
      [...root.inventory.values()].map(n => [n.sourceReference?.path,
        [...n.edgesOut.values()].map(e => [e.name, e.peerConflicted, e.valid])])]
    throw done
  }
  const clock = (event, key) => {
    if (event === 'start' && key === 'idealTree:#root') {
      arb.options.global = !!options.global
      arb.idealTree.meta.checkYarnLock = s => s
      Object.defineProperty(arb.idealTree, 'edgesOut', { value: roots.map(key => owner.edgesOut.get(key)) })
      if (native) {
        throw ready
      }
    }
  }
  const read = pacote.manifest
  pacote.manifest = state.manifest
  process.on('time', clock)
  try {
    try {
      await arb.buildIdealTree()
      assert.fail('placement not reached')
    } catch (error) {
      if (error !== ready) {
        throw error
      }
      const tasks = await collect(arb, state, arb.idealTree, resolver(arb, state, api))
      assert(tasks.length > 0)
      intercept(tasks[0])
    }
  } catch (error) {
    if (error !== done) {
      throw error
    }
    return observed
  } finally {
    process.off('time', clock)
    pacote.manifest = read
    intercept = null
    assert.deepEqual(files(path), before)
  }
}

module.exports = { sample, original }
