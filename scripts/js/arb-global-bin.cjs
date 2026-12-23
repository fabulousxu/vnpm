'use strict'

// test/arborist/reify.js: global, rollbacks, update a single global package.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, relative, dirname } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { write, graph } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const tar = old('tar')
const create = Symbol.for('createSparseTree')
const trash = Symbol.for('trashList')
const now = Date.now()
Date.now = () => now

const archive = (name, next) => {
  const path = resolve('source', name, next)
  write(path, { package: {
    'package.json': JSON.stringify({ name, version: '2.0.0', bin: { [next]: 'run' } }),
    run: '#!/usr/bin/env node\n',
  } })
  const file = resolve(path, 'new.tgz')
  tar.c({ sync: true, file, portable: true, gzip: true, cwd: path }, ['package'])
  return 'file:' + file
}

const trial = (id, name, kind, rollback, spec) => async (Api, trace) => {
  const prefix = resolve('prefix-' + id)
  const cache = resolve('cache-' + id)
  const path = resolve(prefix, 'lib')
  const dir = resolve(path, 'node_modules', name)
  const bin = resolve(prefix, 'bin/demo')
  const page = resolve(prefix, 'share/man/man1/demo.1')
  const pkg = { name, version: '1.0.0', bin: { demo: 'bin/old' } }
  if (kind === 'multi') {
    pkg.bin.second = 'bin/second'
  }
  if (kind === 'manual') {
    pkg.man = ['doc/demo.1']
  }
  write(prefix, { bin: { keep: 'keep' }, lib: { node_modules: { untouched: {
    'package.json': '{"name":"untouched","version":"1.0.0"}', keep: 'keep',
  } } } })
  write(dir, {
    'package.json': JSON.stringify(pkg), bin: { old: 'old', second: 'other' }, doc: { 'demo.1': 'old' },
  })
  const link = (slot, target) => {
    fs.mkdirSync(dirname(slot), { recursive: true })
    fs.symlinkSync(relative(dirname(slot), resolve(dir, target)), slot)
  }
  if (kind !== 'absent') {
    link(bin, 'bin/old')
  }
  if (kind === 'multi') {
    link(resolve(prefix, 'bin/second'), 'bin/second')
  }
  if (kind === 'manual') {
    link(page, 'doc/demo.1')
  }
  const before = snapshot(prefix)
  const arb = new Api({ path, cache, offline: true, global: true, audit: false, ignoreScripts: true })
  const build = arb[create]
  const failure = new Error('sparse interrupted')
  arb[create] = function (...args) {
    trace.push([...this[trash]], snapshot(prefix))
    if (rollback) {
      throw failure
    }
    return build.apply(this, args)
  }
  try {
    const tree = await arb.reify(spec ? { add: [spec] } : { rm: [name] })
    assert(!rollback)
    if (spec) {
      const command = resolve(prefix, kind === 'replace' ? 'bin/new' : 'bin/demo')
      assert.equal(fs.readlinkSync(command), relative(dirname(command), resolve(dir, 'run')))
      assert.equal(JSON.parse(fs.readFileSync(resolve(dir, 'package.json'))).version, '2.0.0')
      if (kind === 'replace') {
        assert(!fs.lstatSync(bin, { throwIfNoEntry: false }))
      }
    } else {
      assert(!fs.lstatSync(bin, { throwIfNoEntry: false }))
      assert(!fs.lstatSync(dir, { throwIfNoEntry: false }))
      assert(!fs.lstatSync(page, { throwIfNoEntry: false }))
    }
    return graph(tree, Api)
  } catch (error) {
    if (rollback) {
      assert.equal(error, failure)
      assert.deepEqual(snapshot(prefix), before)
    }
    throw error
  } finally {
    trace.push(snapshot(prefix))
    assert.equal(fs.readFileSync(resolve(prefix, 'bin/keep'), 'utf8'), 'keep')
    assert.equal(fs.readFileSync(resolve(path, 'node_modules/untouched/keep'), 'utf8'), 'keep')
    if (Api === original) {
      fs.renameSync(prefix, prefix + '-original')
      if (fs.existsSync(cache)) {
        fs.renameSync(cache, cache + '-original')
      }
    }
  }
}

const blocked = (id, kind) => async (Api, trace) => {
  const prefix = resolve('protected-' + id)
  const path = resolve(prefix, 'lib')
  const slot = resolve(path, 'node_modules/demo')
  const arb = new Api({ path, global: true, offline: true, ignoreScripts: true })
  const bin = resolve(prefix, 'bin/demo')
  write(slot, { marker: 'keep' })
  write(prefix, { bin: {}, keep: { 'file': 'untouched' } })
  const owner = kind === 'sibling' ? slot + '-other' : slot
  if (kind === 'file') {
    fs.writeFileSync(bin, 'retained')
  } else if (kind === 'directory') {
    write(bin, { keep: 'retained' })
  } else if (kind === 'parent') {
    fs.rmdirSync(dirname(bin))
    fs.symlinkSync('keep', dirname(bin))
  } else {
    fs.symlinkSync(kind === 'foreign' ? '../keep/file' : relative(dirname(bin), resolve(owner, 'marker')), bin)
  }
  const node = { globalTop: true, path: slot, binPaths: [bin] }
  arb[Symbol.for('addNodeToTrashList')](node, true)
  const target = [...arb[trash]][1]
  if (kind === 'occupied') {
    fs.writeFileSync(target, 'do not overwrite')
  }
  const before = snapshot(prefix)
  trace.push(before)
  const move = Symbol.for('renamePath')
  await assert.rejects(arb[move](bin, kind === 'other' ? target + '-other' : target),
    { code: 'EUNSAFEPATH' })
  assert.deepEqual(snapshot(prefix), before)
  trace.push(snapshot(prefix))
}

const tests = async (compare, protect) => {
  let id = 0
  for (const name of ['demo', '@org/demo']) {
    for (const kind of ['normal', 'multi', 'manual', 'absent', 'update', 'replace']) {
      const spec = kind === 'update' || kind === 'replace'
        ? archive(name, kind === 'update' ? 'demo' : 'new') : null
      for (const rollback of [false, true]) {
        const { state } = await compare(trial(id++, name, kind, rollback, spec))
        if (rollback) {
          assert.equal(state.error.message, 'sparse interrupted')
        } else {
          assert(!state.error)
        }
      }
    }
  }
  for (const kind of ['file', 'directory', 'sibling', 'foreign', 'parent', 'occupied', 'other']) {
    const { state } = await protect(blocked(id++, kind))
    assert(!state.error)
  }
  const owner = 'node_modules/demo'
  for (const [op, file] of [
    ['register', 'bin/sub/command'], ['register', 'bin/..'], ['register', 'bin/.git'],
    ['register', 'other/demo'], ['register', 'share/man/man2/demo.1'],
    ['register', 'share/man/man1/demo.1/child'], ['register', '../bin/demo'],
    ['target', 'node_modules/demo-other/file'], ['target', owner], ['target', owner + '/.Git/config'],
    ['target', owner + '/../file'], ['target', owner + '//nested'],
  ]) {
    const { state } = await protect(() => call('arb.globalBin', [op, owner, file]))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFEPATH')
  }
  for (const fields of [null, {}, ['register', null, 'bin/x'], ['target', owner], ['move', owner, 'bin/demo']]) {
    const { state } = await protect(() => call('arb.globalBin', fields))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-global-bin', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
