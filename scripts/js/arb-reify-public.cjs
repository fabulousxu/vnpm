'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { write, graph } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')

const project = kind => {
  const pkg = { name: 'test-project', version: '1.0.0' }
  const base = {}
  if (kind === 'extraneous') {
    base.node_modules = { old: { 'package.json': '{"name":"old","version":"1.0.0"}', 'text': 'old' } }
  } else if (kind === 'file' || kind === 'workspace' || kind === 'dev') {
    base.lib = { 'package.json': '{"name":"demo","version":"2.1.0"}', 'index.js': 'module.exports = 42\n' }
    if (kind === 'workspace') {
      pkg.workspaces = ['lib']
    } else {
      pkg[kind === 'dev' ? 'devDependencies' : 'dependencies'] = { demo: 'file:lib' }
    }
  } else if (kind === 'invalid') {
    return { 'package.json': '{"name":' }
  }
  return { 'package.json': JSON.stringify(pkg, null, 2) + '\n', ...base }
}

const trial = (kind, mode, index) => async (Api, effects) => {
  const path = resolve('project-' + index)
  write(path, project(kind))
  const options = { ...mode, ignoreScripts: true, cache: resolve(path, '.cache'), offline: true, path }
  const arb = new Api(options)
  const before = snapshot(path)
  effects.push(before)
  try {
    const task = mode.omit ? arb.reify({ omit: mode.omit }) : arb.reify()
    assert(task instanceof Promise)
    const tree = await task
    assert.equal(arb.actualTree, tree)
    assert.equal(arb.idealTree, null)
    if (mode.dryRun) {
      assert.deepEqual(snapshot(path), before)
    }
    if (kind === 'extraneous' && !mode.packageLockOnly && !mode.dryRun) {
      if (mode.packageLock === false) {
        assert.equal(fs.readFileSync(resolve(path, 'node_modules/old/text'), 'utf8'), 'old')
        assert.equal(tree.children.get('old').extraneous, true)
      } else {
        assert.equal(fs.existsSync(resolve(path, 'node_modules/old')), false)
      }
    }
    if ((kind === 'file' || kind === 'workspace') && !mode.packageLockOnly && !mode.dryRun) {
      if (kind === 'workspace' && mode.installStrategy === 'linked') {
        assert.equal(tree.children.get('demo').isWorkspace, true)
        assert(!fs.existsSync(resolve(path, 'node_modules')))
        const lock = JSON.parse(fs.readFileSync(resolve(path, 'package-lock.json')))
        assert.deepEqual(lock.packages['node_modules/demo'], { resolved: 'lib', link: true })
      } else {
        assert.equal(fs.readlinkSync(resolve(path, 'node_modules/demo')), '../lib')
      }
    }
    return [graph(tree, Api), arb.auditReport && arb.auditReport.toJSON(),
      arb.diff && [arb.diff.action, arb.diff.children.map(child => [child.action, child.location])],
      [...arb.scriptsRun], [...arb.explicitRequests].map(edge => edge.name)]
  } finally {
    effects.push(snapshot(path))
    if (Api === original) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async compare => {
  let index = 0
  for (const kind of ['empty', 'extraneous', 'file', 'workspace', 'dev', 'invalid']) {
    for (const mode of [{}, { audit: false }, { dryRun: true }, { packageLockOnly: true },
      { packageLockOnly: true, dryRun: true }, { save: false }, { omit: ['dev'] },
      { lockfileVersion: 2 }, { formatPackageLock: false }, { packageLock: false },
      { installStrategy: 'linked' }, { global: true, packageLockOnly: true }]) {
      const { state } = await compare(trial(kind, mode, index++))
      if (mode.global) {
        assert.equal(state.error.message, 'cannot generate lockfile for global packages')
      } else if (kind === 'invalid') {
        assert(state.error)
      } else {
        assert(!state.error)
      }
    }
  }
}

run('arb-reify-public', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
