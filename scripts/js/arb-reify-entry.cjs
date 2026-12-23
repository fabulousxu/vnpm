'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const EventEmitter = require('node:events')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { write } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist')
const original = old('@npmcli/arborist')
const handling = require('../../workspaces/arborist/lib/signal-handling.js')
const upstream = old('@npmcli/arborist/lib/signal-handling.js')
const provider = old('@npmcli/arborist/lib/audit-report.js')
const entry = require('../../workspaces/arb-reify-entry.cjs')
const load = Symbol.for('loadTrees')
const diff = Symbol.for('diffTrees')
const save = Symbol.for('saveIdealTree')
const steps = ['retireShallowNodes', 'createSparseTree', 'loadBundlesAndUpdateTrees', 'unpackNewModules',
  'moveBackRetiredUnchanged', 'build', 'removeTrash']

const trial = (index, options, strategy, fail) => async (Api, effects) => {
  const path = resolve('case-' + index)
  if (index % 3) {
    write(path, { node_modules: index % 2 ? 'obstacle' : {} })
  }
  const tree = new Api.Node({ path, pkg: { name: 'app', version: '1.0.0' } })
  const meta = new Api.Shrinkwrap({ path })
  meta.reset()
  tree.meta = meta
  const arb = new Api({ path, idealTree: tree, ignoreScripts: true, offline: true, ...structuredClone(options) })
  const flat = { realpath: path, children: new Map(), fsChildren: new Set() }
  const state = { validated: new Set(), createdLinks: new Set() }
  const args = { installStrategy: strategy, omit: ['dev', 'optional', 'dev'] }
  const filter = new Set([tree])
  const failure = new Error('failed ' + fail)
  const handler = Api === original ? upstream : handling
  const prior = handler.process
  const previous = provider.load
  const linked = !options.global && (strategy || options.installStrategy) === 'linked'
  const currentFiles = () => fs.existsSync(path) ? snapshot(path) : null
  const visit = name => {
    effects.push([name, arb.idealTree === tree, arb.idealTree === flat, !!arb.actualTree,
      arb.auditReport instanceof Promise, currentFiles()])
    if (fail === name) {
      throw failure
    }
  }
  arb[load] = async supplied => {
    assert.equal(supplied, args)
    visit('load')
    if (index % 2) {
      arb.actualTree = new Api.Node({ path, pkg: { name: 'actual' } })
    }
  }
  arb.createIsolatedTree = async () => {
    visit('isolate')
    return flat
  }
  arb[diff] = async () => {
    assert.equal(arb.idealTree, linked ? flat : tree)
    if (Api === current) {
      assert.deepEqual([...state.omit], ['dev', 'optional'])
      assert.equal(!!state.linkedActual, !!(linked && arb.actualTree))
    }
    visit('diff')
  }
  arb[save] = async supplied => {
    assert.equal(supplied, args)
    assert.equal(arb.idealTree, tree)
    visit('save')
  }
  for (const name of steps) {
    arb[Symbol.for(name)] = async () => visit(name)
  }
  for (const name of ['rollbackRetireShallowNodes', 'rollbackCreateSparseTree', 'rollbackMoveBackRetiredUnchanged']) {
    arb[Symbol.for(name)] = async error => {
      visit(name)
      throw error
    }
  }
  arb.workspaceDependencySet = (target, members, root) => {
    effects.push(['scope', target === tree, members, root])
    return filter
  }
  const local = {
    load (target, opts) {
      assert.equal(target, tree)
      assert.notEqual(opts, arb.options)
      effects.push(['report', opts.filterSet === filter, opts.workspaces])
      return Promise.resolve({ done: true })
    },
  }
  tree.meta.save = async () => {
    visit('hidden')
  }
  const time = (...values) => effects.push(['time', ...values])
  const progress = (...values) => effects.push(['progress', ...values])
  handler.process = new EventEmitter()
  provider.load = local.load
  process.on('time', time)
  process.on('progress', progress)
  try {
    effects.push(['before', currentFiles()])
    const task = Api === original ? arb.reify(args) :
      entry.reify(arb, state, args, () => entry.quick(arb, state, local))
    assert(task instanceof Promise)
    const result = await task
    assert.equal(result, tree)
    assert.equal(arb.actualTree, tree)
    assert.equal(arb.idealTree, null)
    return [arb.auditReport, tree.meta.hiddenLockfile, tree.meta.filename]
  } catch (error) {
    if (error !== failure && error.code !== 'ESHRINKWRAPGLOBAL') {
      throw new assert.AssertionError({ message: error.stack })
    }
    if (['diff', 'build', 'save'].includes(fail)) {
      assert.equal(arb.idealTree, tree)
    }
    throw error
  } finally {
    process.off('time', time)
    process.off('progress', progress)
    provider.load = previous
    handler.process = prior
    effects.push(['after', arb.idealTree === tree, arb.idealTree === flat, arb.actualTree === tree,
      arb.auditReport instanceof Promise, currentFiles()])
    if (Api === current) {
      assert(!state.linkedActual && !state.logical)
    }
    if (Api === original && fs.existsSync(path)) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (const options of [
    {}, { dryRun: true }, { packageLockOnly: true }, { global: true }, { global: true, packageLockOnly: true },
    { audit: false }, { installStrategy: 'linked' }, { installStrategy: 'linked', audit: false, dryRun: true },
    { workspaces: ['ws'] }, { workspaces: ['ws'], includeWorkspaceRoot: true },
    { workspacesEnabled: false }, { installStrategy: 'linked', packageLockOnly: true },
  ]) {
    for (const strategy of [undefined, 'hoisted', 'linked', '']) {
      for (const fail of [null, 'load', 'isolate', 'diff', 'build', 'save']) {
        const { state, effects } = await compare(trial(index++, options, strategy, fail))
        assert.equal(effects.at(-1)[0], 'after')
        const conflict = options.global && options.packageLockOnly
        const failed = !!(conflict || fail && effects.some(e => e[0] === fail))
        assert.equal(!!state.error, failed)
        if (conflict) {
          assert.equal(state.error.message, 'cannot generate lockfile for global packages')
        }
      }
    }
  }
  for (const bad of [true, false, 3, [], {}, ['linked']]) {
    const { state } = await protect(() => call('arb.reifyEntry', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-entry', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
