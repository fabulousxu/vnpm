'use strict'

// Compare the private sweep via the public entry point. Only the
// unrelated tree construction, install and save steps are stubbed.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { write } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist')
const original = old('@npmcli/arborist')
const sweep = require('../../workspaces/arb-reify-sweep.cjs')
const save = Symbol.for('saveIdealTree')
const actions = [
  'loadTrees', 'diffTrees', 'retireShallowNodes', 'createSparseTree',
  'loadBundlesAndUpdateTrees', 'unpackNewModules', 'moveBackRetiredUnchanged', 'build', 'removeTrash',
]

const fixture = (path, mask) => {
  const pkg = { 'package.json': '{}', marker: 'package' }
  const mods = {
    '@scope': { kept: pkg, away: pkg, link: [resolve(path, 'packages/ws')] },
    '@old': { drop: pkg }, '@empty': {},
    real: pkg, stale: pkg, keep: ['../missing'], broken: [resolve(path, 'missing')],
    external: [resolve(path + '-other', 'unowned')], other: { '.keep': '1' },
    plain: 'ignored', '.metadata': pkg,
    '.bin': { tool: 'keep', 'tool.cmd': 'cmd', 'tool.ps1': ['missing'], 'tool.exe': 'unowned',
      'extra.cmd': 'drop', 'case.PS1': 'case', single: 'ok', already: ['tool'] },
  }
  const store = {
    '@scope': { 'kept@1': { marker: 'kept' }, 'old@1': pkg }, '@old': { 'drop@1': pkg },
    'pkg@1': pkg, 'pkg@2': pkg, '@blank': {}, plain: 'file',
  }
  write(path, {
    node_modules: { ...mods, ...(mask & 1 ? { '.store': store } : {}) },
    packages: { ws: { node_modules: mods }, hidden: { node_modules: mods }, other: {} },
  })
  const children = new Map()
  const add = (key, data = {}) => children.set(key,
    { location: mask & 2 ? key.replaceAll('/', '\\') : key, ...data })
  if (mask & 4) {
    add('node_modules/.store/@scope/kept@1/node_modules/@scope/kept', { isInStore: true })
    add('node_modules/.store/pkg@1/node_modules/pkg', { isInStore: true })
    add('node_modules/.store/pkg@1/node_modules/temporary')
    add('node_modules/@scope/kept', { isLink: true, package: { bin: { tool: 't', case: 'x' } } })
    add('node_modules/real', { package: { bin: { already: 'y' } } })
    add('node_modules/keep', { isLink: true })
    add('node_modules/broken', { isLink: true, isUndeclaredWorkspaceLink: true })
    add('not-installed')
  }
  if (mask & 8) {
    add('packages/ws/node_modules/keep', { package: { bin: { single: 'entry' } } })
    add('packages/ws/node_modules/real', { package: { bin: 'old' } })
    add('packages/hidden/node_modules/stale')
  }
  const fsChildren = new Set(['ws', 'hidden', 'other'].map(name =>
    ({ path: resolve(path, 'packages', name), name, packageName: '@scope/' + name })))
  return { children, fsChildren }
}

const trial = (index, mask, options, linked) => async (Api, effects) => {
  const path = resolve('case-' + index)
  const isolated = fixture(path, mask)
  const tree = {}
  const arb = new Api({ path, audit: false, offline: true, ignoreScripts: true, idealTree: tree,
    installStrategy: linked ? 'linked' : 'hoisted', ...structuredClone(options) })
  const before = snapshot(path)
  effects.push(before)
  try {
    if (Api === original) {
      const end = new Error('end of sweep')
      for (const key of actions) {
        arb[Symbol.for(key)] = async () => {}
      }
      arb.createIsolatedTree = async () => isolated
      arb[save] = async () => {
        assert.equal(arb.idealTree, tree)
        throw end
      }
      assert.equal(await arb.reify().catch(e => e), end)
    } else {
      arb.idealTree = isolated
      await sweep(arb, linked)
    }
    const after = snapshot(path)
    effects.push(after)
    const modules = resolve(path, 'node_modules')
    const exists = name => fs.lstatSync(resolve(modules, name), { throwIfNoEntry: false }) !== undefined
    const selected = !options.workspaces?.length || options.includeWorkspaceRoot
    if (options.dryRun || options.packageLockOnly) {
      assert.deepEqual(after, before)
    } else if (linked && selected) {
      assert(!exists('broken'))
      assert(!exists('stale'))
      assert(!exists('@old'))
      assert(!exists('.bin/tool.ps1'))
      assert.equal(exists('real'), !!(mask & 4))
      assert.equal(exists('.bin/tool.cmd'), !!(mask & 4))
    }
    for (const kept of ['external', 'other', 'plain', '.metadata', '@empty']) {
      assert(exists(kept))
    }
    if (linked && !options.dryRun && !options.packageLockOnly) {
      assert.equal(exists('.store/@scope/kept@1'), !!((mask & 1) && (mask & 4)))
      assert(!exists('.store/@old'))
    }
  } finally {
    if (Api === original) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (let mask = 0; mask < 16; ++mask) {
    for (const linked of [true, false]) {
      for (const opts of [
        {}, { workspacesEnabled: false }, { workspaces: ['ws'] }, { workspaces: ['@scope/ws'] },
        { workspaces: ['other', 'hidden'] }, { workspaces: ['absent'] },
        { workspaces: ['ws'], includeWorkspaceRoot: true }, { dryRun: true }, { packageLockOnly: true },
      ]) {
        const { state } = await compare(trial(index++, mask, opts, linked))
        assert(!state.error)
      }
    }
  }
  const malformed = new Set([0, 1, 2, 8, 9, 11])
  let bad = 0
  for (const request of [
    [], true, {}, ['key', 'node_modules/.store'], ['key', 'node_modules/.store/../foo'],
    ['entry', '../node_modules/dep'], ['dirs', false, ['other'], []], ['dirs', true, [], ['../node_modules']],
    ['keys', null, []], ['bins', [], [[]]], ['entries', '/dir', '.', [], []],
    ['entries', '/dir', 'node_modules', [], [[false, false]]],
  ]) {
    const { state } = await protect(() => call('arb.reifySweep', request))
    assert(['EUNSAFEPATH', 'EAPIPROTOCOL'].includes(state.error.properties[1][0][3][1]))
    assert.equal(state.error.properties[1][0][3][1], malformed.has(bad++) ? 'EAPIPROTOCOL' : 'EUNSAFEPATH')
  }
}

run('arb-reify-sweep', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
