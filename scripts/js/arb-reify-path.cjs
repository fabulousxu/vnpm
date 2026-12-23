'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, dirname, basename } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { files, write } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const move = Symbol.for('renamePath')
const start = Symbol.for('retireShallowNodes')
const undo = Symbol.for('rollbackRetireShallowNodes')
const trash = Symbol.for('trashList')
const record = path => files(path).map(([file, mode, count, , , bytes]) => [file, mode, count, bytes])
const seed = (file, style) => {
  const sample = [null, 'abc', {}, { lib: { file: 'def' } }, ['../link']][style]
  if (sample !== null) {
    write(dirname(file), { [basename(file)]: sample })
    if (style === 1) {
      fs.chmodSync(file, 0o751)
    }
  }
}

const trial = (index, a, b, pattern, retried) => async (Api, trace) => {
  const path = write(resolve('trial-' + index), {})
  const [from, to] = pattern.map(file => resolve(path, file))
  seed(from, a)
  seed(to, b)
  const arb = new Api({ path, offline: true })
  const rename = arb[move]
  arb[move] = function (...args) {
    trace.push([this === arb, args])
    return rename.call(this, ...args)
  }
  const source = a && fs.lstatSync(from).ino
  trace.push(record(path))
  try {
    return await arb[move](from, to, retried)
  } finally {
    const after = fs.lstatSync(to, { throwIfNoEntry: false })
    trace.push([record(path), after && after.ino === source])
    fs.rmSync(path, { recursive: true })
  }
}

const restore = (index, mask) => async (Api, trace) => {
  const path = write(resolve('restore-' + index), {})
  const arb = new Api({ path, offline: true })
  const dir = resolve(path, 'node_modules')
  const bin = resolve(dir, '.bin/a')
  const actual = { path: resolve(dir, 'a'), binPaths: [bin] }
  seed(actual.path, mask & 1 ? 3 : 1)
  if (mask & 2) {
    seed(bin, 4)
  } else {
    fs.mkdirSync(dirname(bin), { recursive: true })
  }
  const before = record(path)
  arb.diff = { children: [{ actual, action: mask & 4 ? 'REMOVE' : 'CHANGE' }] }
  const cause = new Error('rollback')
  if (mask & 8) {
    cause.code = 'ESTRICTALLOWSCRIPTS'
  }
  try {
    const phase = await arb[start]()
    trace.push([phase, before, record(path), [...arb[trash]]])
    assert.equal(await arb[undo](cause).catch(e => e), cause)
    assert.deepEqual(record(path), before)
    return record(path)
  } finally {
    fs.rmSync(path, { recursive: true })
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (const pattern of [
    ['node_modules/a', 'node_modules/.a-old'],
    ['ws/node_modules/@org/p', 'ws/node_modules/@org/.p-prev'],
    ['node_modules/.bin/$1', 'node_modules/.bin/$2'],
    ['node_modules/.p-prev/node_modules/pkg/lib', 'node_modules/p/node_modules/pkg/lib'],
  ]) {
    for (let a = 0; a < 5; ++a) {
      for (let b = 0; b < 5; ++b) {
        for (const retried of [false, true]) {
          await compare(trial(index++, a, b, pattern, retried))
        }
      }
    }
  }
  for (let mask = 0; mask < 16; mask++) {
    const { state } = await compare(restore(index++, mask))
    assert(!state.error)
  }
  for (const paths of [['', 'x'], ['x', null], [undefined, 'x']]) {
    const { state } = await compare(Api => new Api({ offline: true })[move](...paths))
    assert.equal(state.error.name, 'TypeError')
  }
  for (const [src, dst] of [
    ['path', 'node_modules/a'], ['node_modules/a', 'path'], ['node_modules/a', 'node_modules/a'],
    ['node_modules/a/inner', 'node_modules/a'], ['node_modules/a', 'node_modules/a/inner'],
    ['node_modules/link/file', 'node_modules/a'], ['node_modules/a', 'node_modules/link/file'],
    ['node_modules/a', 'node_modules'], ['node_modules/.git/data', 'node_modules/a'],
  ]) {
    const { state } = await protect(async Api => {
      const path = write(resolve('blocked-' + index++), {
        node_modules: { a: { inner: 'a' }, link: ['../data'] }, data: { file: 'test' }, path: 'keep',
      })
      const before = files(path)
      const arb = new Api({ path, offline: true })
      await assert.rejects(arb[move](resolve(path, src), resolve(path, dst)), { code: 'EUNSAFEPATH' })
      assert.deepEqual(files(path), before)
      fs.rmSync(path, { recursive: true })
    })
    assert(!state.error)
  }
  for (const bad of [1, {}, [], [true], ['pair', 'a', null], ['entry', 5]]) {
    const { state } = await protect(() => call('arb.reifyPath', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-path', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
