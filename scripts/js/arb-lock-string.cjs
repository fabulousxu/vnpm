'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { files, graph, write } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')

const fixture = kind => {
  const pkg = { name: 'app', version: '1.0.0' }
  if (kind === 'invalid') {
    return { 'package.json': '{"name":' }
  }
  const data = {}
  if (kind === 'lock') {
    const lock = { ...pkg, lockfileVersion: 3, requires: true, packages: { '': pkg } }
    data['package-lock.json'] = JSON.stringify(lock, null, '\t').replace(/\n/g, '\r\n') + '\r\n'
  }
  if (kind === 'workspace' || kind === 'local') {
    data.lib = { 'package.json': '{"name":"lib","version":"2.0.0"}' }
    if (kind === 'workspace') {
      pkg.workspaces = ['lib']
    } else {
      pkg.dependencies = { lib: 'file:lib' }
    }
  }
  data['package.json'] = JSON.stringify(pkg, null, 2) + '\n'
  return data
}

const trial = (kind, lockfileVersion, format, warm, index) => async (Api, effects) => {
  const path = write(resolve('project-' + index), fixture(kind))
  const before = files(path)
  effects.push(snapshot(path))
  const arb = new Api({ path, lockfileVersion, offline: true, ignoreScripts: true, cache: resolve(path, '.cache') })
  try {
    const prior = warm ? await arb.buildIdealTree() : null
    const task = format === undefined ? arb.lockfileString() : arb.lockfileString({ format })
    assert(task instanceof Promise)
    const text = await task
    const tree = arb.idealTree
    if (warm) {
      assert.equal(tree, prior)
    }
    const pkg = JSON.parse(text)
    assert.equal(pkg.name, 'app')
    assert.equal(pkg.lockfileVersion, lockfileVersion ?? 3)
    const compact = await arb.lockfileString({ format: false })
    assert.equal(arb.idealTree, tree)
    assert.equal(compact.includes('\n'), false)
    assert.deepEqual(JSON.parse(compact), pkg)
    return [text, compact, graph(tree, Api)]
  } finally {
    assert.deepEqual(files(path), before)
    effects.push(snapshot(path))
    if (Api === original) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async compare => {
  let index = 0
  for (const kind of ['empty', 'lock', 'local', 'workspace', 'invalid']) {
    for (const version of [undefined, 1, 2, 3]) {
      for (const format of [undefined, false, true, 0, 4, '\t']) {
        for (const warm of [false, true]) {
          const { state } = await compare(trial(kind, version, format, warm, index++))
          assert.equal(!!state.error, kind === 'invalid')
        }
      }
    }
  }
}

run('arb-lock-string', 'arborist/index', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
