'use strict'

const assert = require('node:assert/strict')
const { resolve, join } = require('node:path')
const fs = require('node:fs')
const { old, run } = require('./arb-live.cjs')
const { write, files } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist')
const original = old('@npmcli/arborist')
const retire = Symbol.for('retireShallowNodes')
const start = Symbol.for('moveBackRetiredUnchanged')
const undo = Symbol.for('rollbackMoveBackRetiredUnchanged')
const reify = Symbol.for('reifyNode')
const move = Symbol.for('moveContents')
const rename = Symbol.for('renamePath')
const trash = Symbol.for('trashList')
const json = JSON.stringify

const trial = (index, mask, mode) => async (Api, effects) => {
  const root = write(resolve('case-' + index), { other: { marker: 'unrelated' } })
  const name = mask & 1 ? '@s/dep' : 'dep'
  const parent = resolve(root, 'node_modules', mask & 2 ? '@outer/parent' : 'parent')
  const path = resolve(parent, 'node_modules', name)
  const pkg = { name, version: '1.0.0', bin: { tool: 'bin/tool' } }
  if (mask & 4) {
    pkg.bundleDependencies = ['bundled']
  }
  const left = write(resolve(parent, 'node_modules'), {
    '.bin': { tool: 'installed', 'tool.cmd': 'cmd', other: 'retained' },
  })
  assert.equal(left, resolve(parent, 'node_modules'))
  write(path, {
    'package.json': json(pkg), bin: { tool: 'script' }, lib: { 'foo.js': 'source' },
    '.dot': 'sample', module: ['bin/tool'],
    node_modules: {
      extra: { preserve: 'belongs to parent' },
      bundled: { 'package.json': json({ name: 'bundled', version: '1.0.0' }), member: 'content' },
    },
  })
  fs.chmodSync(join(path, 'bin/tool'), 0o751)
  const node = { name, package: pkg, path, inDepBundle: !!(mask & 8), isLink: !!(mask & 16) }
  const actual = { path: parent, binPaths: [] }
  const diff = { action: mask & 32 ? 'REMOVE' : 'CHANGE', actual, unchanged: [node] }
  const arb = new Api({ path: root, offline: true, audit: false })
  arb.diff = { children: [{ action: 'ADD' }, { action: null }, diff] }
  const timer = (...event) => effects.push(['timer', ...event])
  const before = snapshot(root)
  const inodes = new Map(files(root).map(([key, , , ino]) => [key, ino]))
  const mark = Object.assign(new Error('controlled error'), { code: mode.strict ? 'ESTRICTALLOWSCRIPTS' : 'EBUILD' })
  const failure = new Error('cannot restore child')
  arb[reify] = async item => {
    assert.equal(item, node)
    effects.push(['link', item.path, fs.statSync(resolve(item.path, '..')).isDirectory()])
  }
  const originalMove = arb[move]
  let back = false
  arb[move] = async function (item, from) {
    effects.push(['move', item === node, item.path, from, item.package === pkg])
    if ((mode.forward && !back) || (mode.fail && back)) {
      throw failure
    }
    const result = await originalMove.call(this, item, from)
    effects.push(['moved', result])
    return result
  }
  process.on('time', timer)
  try {
    effects.push(before)
    await arb[retire]()
    effects.push(['retired', [...arb[trash]], snapshot(root)])
    const result = await arb[start]().catch(er => er)
    effects.push(['restored', result === failure, result === true, snapshot(root)])
    if (result instanceof Error) {
      assert.equal(result, failure)
    } else if (!node.isLink && !node.inDepBundle) {
      assert.equal(fs.statSync(join(path, 'bin/tool')).ino, inodes.get(join(path, 'bin/tool')))
    }
    back = true
    const err = await arb[undo](mark).catch(er => er)
    effects.push(['undo', err === mark, err === failure, err instanceof AggregateError, err.code,
      err.message, err.cause === mark, err.errors?.map(e => [e.message, e.cause === failure]), snapshot(root)])
    if (mode.fail && !node.isLink && !node.inDepBundle) {
      if (mode.strict) {
        assert.equal(err.cause, mark)
        assert.equal(err.errors.length, 1)
      } else {
        assert.equal(err, failure)
      }
    } else {
      assert.equal(err, mark)
      assert.deepEqual(snapshot(root), before)
      assert.deepEqual(new Map(files(root).map(([key, , , ino]) => [key, ino])), inodes)
    }
  } finally {
    process.off('time', timer)
    fs.rmSync(root, { recursive: true })
  }
}

// Observe the exact rename list, values and late failure in isolation.
const transfers = (index, mask) => async (Api, effects) => {
  const path = resolve('transfer-' + index)
  const name = mask & 1 ? '@s/dep' : 'dep'
  const source = resolve(path, 'node_modules/.retired/node_modules', name)
  const target = resolve(path, 'node_modules/parent/node_modules', name)
  const pkg = { name, bin: { demo: 'bin' } }
  write(source, { a: 'text', b: {}, c: ['a'], node_modules: { untouched: {} } })
  write(resolve(path, 'node_modules/.retired/node_modules/.bin'), { demo: 'shim', 'demo.ps1': 'ps1' })
  const before = files(path)
  const arb = new Api({ path, offline: true })
  let count = 0
  arb[rename] = async (from, to) => {
    const i = count++
    effects.push(['rename', i, from, to])
    await Promise.resolve()
    if (mask & (2 << i)) {
      throw new Error('failed ' + i)
    }
    return i
  }
  try {
    return await arb[move]({ path: target, package: pkg }, source)
  } finally {
    assert.deepEqual(files(path), before)
    assert.equal(count, 5)
    fs.rmSync(path, { recursive: true })
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (let mask = 0; mask < 64; mask++) {
    for (const mode of [{}, { strict: true }, { fail: true }, { fail: true, strict: true },
      { forward: true }, { forward: true, strict: true }]) {
      const { state } = await compare(trial(index++, mask, mode))
      assert(!state.error)
    }
    const moved = await compare(transfers(index++, mask))
    assert.equal(!!moved.state.error, !!(mask & 62))
  }
  for (const data of [true, false, 3, {}, [], ['child'], ['child', 'a', 1, 'b']]) {
    const { state } = await protect(() => call('arb.reifyRestore', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
  const base = 'node_modules/parent'
  const oldPath = 'node_modules/.parent-old'
  const child = 'node_modules/child'
  for (const paths of [[base, base, child], [base, base + '/retired', child], ['outside', oldPath, child],
    [base, oldPath, '.'], [base, oldPath, 'lib'], [base, oldPath, '../' + child], [base, oldPath, '.git/' + child]]) {
    const { state } = await protect(() => call('arb.reifyRestore', ['child', ...paths]))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFEPATH')
  }
}

run('arb-reify-restore', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
