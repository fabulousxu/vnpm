'use strict'

// test/arborist/reify.js: global, fail early if bins will conflict,
// do not delete root-bundled deps in global update.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, relative, dirname } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { write, graph } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
// Both implementations report elapsed Date.now() time inside the raw
// cache-hit log. Give this isolated offline experiment the same clock.
const now = Date.now()
Date.now = () => now
const tar = old('tar')
const sparse = Symbol.for('createSparseTree')

const archive = (name, bundled, version = '1.0.0') => {
  const pkg = { name, version, bin: { demo: 'bin/cli' } }
  const layout = { bin: { cli: '#!/usr/bin/env node\n' } }
  if (bundled) {
    pkg.bundleDependencies = ['dep']
    pkg.dependencies = { dep: '^1.0.0' }
    layout.node_modules = { dep: {
      'package.json': '{"name":"dep","version":"1.0.0"}',
      'data': 'bundled',
    } }
  }
  const source = resolve('archives', name, version, String(bundled))
  write(source, { package: { ...layout, 'package.json': JSON.stringify(pkg) } })
  const file = resolve(source, 'demo.tgz')
  tar.c({ cwd: source, file, sync: true, portable: true, gzip: true }, ['package'])
  return 'file:' + file
}

const trial = (id, name, bundled, spec, mode) => async (Api, trace) => {
  const prefix = resolve('prefix-' + id)
  const cache = resolve('cache-' + id)
  const conflict = mode === 'conflict'
  write(prefix, {
    lib: { 'unchanged': 'library' },
    bin: { other: 'retained', ...(conflict ? { demo: 'retained' } : {}) },
  })
  const path = resolve(prefix, 'lib')
  const options = {
    path, cache, global: true, offline: true, audit: false, ignoreScripts: true,
    binLinks: mode !== 'no-bins', dryRun: mode === 'dry',
  }
  const arb = new Api(options)
  const command = resolve(prefix, 'bin/demo')
  const slot = resolve(path, 'node_modules', name)
  const before = snapshot(prefix)
  const create = arb[sparse]
  arb[sparse] = function (...args) {
    trace.push(this.diff.leaves.map(({ action, ideal }) => [
      action, ideal?.path, ideal?.top?.path, ideal?.global, ideal?.globalTop,
    ]))
    return create.apply(this, args)
  }
  if (conflict) {
    arb.rebuild = async () => { assert.fail('rebuild after global conflict') }
  }
  try {
    const tree = await arb.reify({ add: [spec], ...(mode === 'linked' ? { installStrategy: 'linked' } : {}) })
    assert.equal(tree, arb.actualTree)
    assert.equal(tree.children.get(name).globalTop, true)
    if (options.dryRun) {
      assert.deepEqual(snapshot(prefix), before)
    } else {
      assert.equal(JSON.parse(fs.readFileSync(resolve(slot, 'package.json'))).name, name)
      if (bundled) {
        assert.equal(fs.readFileSync(resolve(slot, 'node_modules/dep/data'), 'utf8'), 'bundled')
      }
      if (options.binLinks) {
        assert.equal(fs.readlinkSync(command), relative(dirname(command), resolve(slot, 'bin/cli')))
      } else {
        assert(!fs.lstatSync(command, { throwIfNoEntry: false }))
      }
    }
    return [graph(tree, Api), arb.diff.children.map(n => [n.location, n.action])]
  } finally {
    trace.push(snapshot(prefix))
    assert.equal(fs.readFileSync(resolve(prefix, 'bin/other'), 'utf8'), 'retained')
    if (conflict) {
      assert.equal(fs.readFileSync(command, 'utf8'), 'retained')
    }
    if (Api === original) {
      fs.renameSync(prefix, prefix + '-original')
      if (fs.existsSync(cache)) {
        fs.renameSync(cache, cache + '-original')
      }
    }
  }
}

const tests = async (compare, protect) => {
  let id = 0
  for (const name of ['demo', '@org/demo']) {
    for (const bundled of [false, true]) {
      const spec = archive(name, bundled)
      for (const mode of ['normal', 'no-bins', 'dry', 'linked', 'conflict']) {
        const { state } = await compare(trial(id++, name, bundled, spec, mode))
        if (mode === 'conflict') {
          assert.equal(state.error.message, 'EEXIST: file already exists')
          assert.deepEqual(state.error.properties, ['Error', [
            ['path', true, true, ['string', resolve('prefix-' + (id - 1), 'bin/demo')]],
            ['code', true, true, ['string', 'EEXIST']],
          ]])
        } else {
          assert(!state.error)
        }
      }
    }
  }
  const top = 'node_modules/demo'
  const bad = [
    ['', top], ['demo', top], ['node_modules/tmp/part', 'node_modules/tmp/part'],
    [top, 'node_modules/demo2'], [top, top + '/other/node_modules/child'],
    [top, top + '/node_modules'], [top, top + '/node_modules/..'],
    [top, top + '/node_modules/../node_modules/child'],
    [top, top + '/node_modules/.git/node_modules/child'],
    ['node_modules/@org', 'node_modules/@org/demo'], ['../node_modules/demo', top],
    ['node_modules/@org/demo', 'node_modules/@org/other/node_modules/dep'],
  ]
  for (const [root, path] of bad) {
    const { state } = await protect(() => call('arb.reifyGlobal', ['sparse', root, path]))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFEPATH')
  }
  for (const fields of [null, [], ['sparse', top], ['sparse', null, top], ['sparse', top, true]]) {
    const { state } = await protect(() => call('arb.reifyGlobal', fields))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-global', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
