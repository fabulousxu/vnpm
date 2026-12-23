'use strict'

// test/isolated-mode.js: npm link and file: dependencies across the root boundary.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, relative } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { files, graph, write } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const sweep = require('../../workspaces/arb-reify-sweep.cjs')

const pkg = (name, fields) => ({ 'package.json': JSON.stringify({ name, version: '1.0.0', ...fields }) })

const trial = (index, workspace, address, mode, method) => async (Api, effects) => {
  const dir = resolve('trial-' + index)
  const path = resolve(dir, 'project')
  const owner = workspace ? resolve(path, 'packages/ws') : path
  const target = resolve(path, address)
  const deps = { dependencies: { demo: 'file:' + relative(owner, target) } }
  write(path, workspace ? {
    ...pkg('root', { workspaces: ['packages/*'] }), packages: { ws: pkg('ws', deps) },
  } : pkg('root', deps))
  write(target, { ...pkg('demo'), marker: 'preserved' })
  const arb = new Api({ ...mode, path, ignoreScripts: true, offline: true, audit: false, cache: resolve(dir, 'cache') })
  effects.push(snapshot(dir))
  const before = files(target)
  try {
    const tree = await arb.reify({ installStrategy: 'linked', ...method })
    assert.equal(arb.actualTree, tree)
    assert.deepEqual(files(target), before)
    const link = resolve(owner, 'node_modules/demo')
    if (mode.dryRun || mode.packageLockOnly) {
      assert.equal(fs.lstatSync(link, { throwIfNoEntry: false }), undefined)
    } else {
      assert(fs.lstatSync(link).isSymbolicLink())
      assert.equal(fs.realpathSync(link), target)
    }
    return graph(tree, Api)
  } finally {
    effects.push(snapshot(dir))
    if (Api === original) {
      fs.renameSync(dir, dir + '-original')
    }
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (const workspace of [true, false]) {
    for (const address of ['../demo', '../other/demo', '..internal/demo', 'demo']) {
      for (const mode of [{}, { save: false }, { dryRun: true }, { packageLockOnly: true }]) {
        const { state } = await compare(trial(index++, workspace, address, mode, {}))
        assert(!state.error)
      }
      // These flags control writing on the constructor. Passing them to
      // reify alone still installs the local package in the original API.
      for (const method of [{ dryRun: true }, { packageLockOnly: true }]) {
        const { state } = await compare(trial(index++, workspace, address, {}, method))
        assert(!state.error)
      }
    }
  }
  for (const address of ['..', '../demo', '../../demo']) {
    for (const workspaces of [[], ['demo'], ['@s/demo']]) {
      const { state } = await protect(async () => {
        const path = resolve('case-' + index++, 'projects/app')
        const target = resolve(path, address)
        const mods = { stale: { ...pkg('stale'), marker: 'keep' }, '.bin': { demo: 'keep' } }
        write(target, { node_modules: mods })
        write(path, { '..internal': { node_modules: mods } })
        const fsChildren = [target, resolve(path, '..internal')].map(path =>
          ({ path, name: 'demo', packageName: '@s/demo' }))
        const before = files(resolve(target, 'node_modules'))
        await sweep({ path, options: { workspaces }, idealTree: { children: [], fsChildren } }, true)
        assert.deepEqual(files(resolve(target, 'node_modules')), before)
        assert.deepEqual(fs.readdirSync(resolve(path, '..internal/node_modules')), ['.bin'])
        assert.deepEqual(fs.readdirSync(resolve(path, '..internal/node_modules/.bin')), [])
      })
      assert(!state.error)
    }
  }
}

run('arb-sweep-owner', 'arborist/index', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
