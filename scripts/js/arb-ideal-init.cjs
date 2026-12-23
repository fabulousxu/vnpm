'use strict'

const assert = require('node:assert/strict')
const { join, resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, graph, write } = require('./arb-tree.cjs')
const { DepsQueue } = require('../../workspaces/arb-ideal-queue.cjs')
const prepare = require('../../workspaces/arb-ideal-settings.cjs')
const init = require('../../workspaces/arb-ideal-init.cjs')
const candidate = require('../../workspaces/arborist/lib/index.js')
const original = old('@npmcli/arborist')
const json = JSON.stringify
const map = Symbol.for('setWorkspaces')

const sample = (base, options, errorAt) => async (Api, effects) => {
  const path = join(base, 'project')
  const before = files(base)
  const end = new Error('observed init')
  let arb
  class Probe extends Api {
    constructor (opts) {
      super(opts)
      effects.push(['constructor', opts.path, arb && opts === arb.options])
    }
    async [map] (node) {
      effects.push(['workspaces', this === arb, node.path, node.isLink])
      if (errorAt === 'workspace') {
        throw new Error('failed to read workspaces')
      }
      return super[map](node)
    }
    async loadVirtual (opts) {
      effects.push(['virtual', this === arb, opts.root.path, !!opts.root.meta])
      if (errorAt === 'virtual') {
        throw new Error('failed to read lock')
      }
      return super.loadVirtual(opts)
    }
    async loadActual (opts) {
      effects.push(['actual', this === arb, opts.root.path, opts.root.meta.loadedFromDisk])
      if (errorAt === 'actual') {
        throw new Error('failed to load files')
      }
      return super.loadActual(opts)
    }
  }
  arb = new Probe({ path, offline: true, ...structuredClone(options) })
  const state = { depsQueue: new DepsQueue() }
  const clock = (phase, key) => {
    if (key === 'idealTree:init') {
      effects.push([phase, key, !!arb.idealTree, arb.virtualTree === null])
      if (phase === 'end') {
        throw end
      }
    }
  }
  process.on('time', clock)
  try {
    if (Api === original) {
      await arb.buildIdealTree()
    } else {
      prepare(arb, state, {})
      await init(arb, state)
    }
    assert.fail('did not observe init')
  } catch (error) {
    if (error !== end) {
      throw error
    }
    const tree = arb.idealTree
    assert.equal(arb.virtualTree, null)
    assert.equal(arb.actualTree, undefined)
    const meta = tree.meta
    return [graph(tree, Api), meta.loadedFromDisk, meta.originalLockfileVersion,
      meta.lockfileVersion, meta.indent, meta.newline, meta.filename, tree.global,
      tree.target.global, tree.target.root === tree, tree.target === tree]
  } finally {
    process.off('time', clock)
    effects.push(['after', !!arb.idealTree, !!arb.actualTree, !!arb.virtualTree,
      arb[Symbol.for('flagsSuspect')], arb[Symbol.for('updateAll')], arb[Symbol.for('updateNames')]])
    assert.deepEqual(files(base), before)
  }
}

const tests = async (compare, protect) => {
  let count = 0
  const make = (project, extra) => write(resolve('init-' + ++count), { project, ...extra })
  const pkg = { name: 'root', version: '1.0.0', dependencies: { child: '^1' } }
  const child = { name: 'child', version: '1.2.3' }
  const disk = { node_modules: { child: { 'package.json': json(child) } } }
  const manifest = { 'package.json': JSON.stringify(pkg, null, 4).replaceAll('\n', '\r\n') + '\r\n' }
  const lock = { 'package-lock.json': json({ ...pkg, lockfileVersion: 3, packages: {
    '': pkg, 'node_modules/child': { version: '1.1.0' },
  } }) }
  const normal = make({ ...manifest, ...disk })
  const full = make({ ...manifest, ...disk, ...lock })
  const empty = make({})
  const link = make(['target'], { target: { ...manifest, ...disk, ...lock } })
  const ws = make({
    'package.json': json({ ...pkg, workspaces: ['ws/*'] }),
    ws: { child: { 'package.json': json(child) } },
    node_modules: { child: ['../ws/child'] },
  })
  for (const base of [empty, normal, full, link, ws]) {
    for (const update of [true, ['child'], undefined]) {
      for (const packageLock of [true, false]) {
        for (const lockfileVersion of [null, 1, 2, 3]) {
          const result = await compare(sample(base, { packageLock, lockfileVersion, update }))
          assert(result.state.value)
        }
      }
    }
    for (const opts of [{ update: true }, { update: ['child'] }, { rm: ['p'] }, { add: ['p'] }]) {
      await compare(sample(base, { ...opts, global: true }))
    }
  }
  for (const text of ['{', 'true', 'null', '[]', json({ ...pkg, overrides: { child: '2' } }),
    json({ ...pkg, workspaces: true }), json({ ...pkg, dependencies: { child: true } })]) {
    const base = make({ 'package.json': text })
    for (const update of [true, false]) {
      await compare(sample(base, { update }))
    }
  }
  for (const text of ['{', '{}', json({ lockfileVersion: 3, packages: {
    '': pkg, 'node_modules/x': { link: true, resolved: 'missing' },
  } })]) {
    await compare(sample(make({ ...manifest, 'package-lock.json': text }), {}))
  }
  const missing = write(resolve('missing'), {})
  const dangling = make(['missing'])
  for (const dir of [missing, dangling]) {
    await compare(sample(dir, {}))
    await compare(sample(dir, { global: true, update: true }))
  }
  for (const at of ['workspace', 'virtual', 'actual']) {
    const result = await compare(sample(normal, {}, at))
    assert.match(result.state.error.message, /^failed to /)
  }
  for (const input of [true, [], {}, 'actual', 1, ['source']]) {
    const { state } = await protect(() => call('arb.idealInit', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-init', 'ideal-init', candidate, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
