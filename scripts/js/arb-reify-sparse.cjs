'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { files, write } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const create = Symbol.for('createSparseTree')
const undo = Symbol.for('rollbackCreateSparseTree')
const rename = Symbol.for('renamePath')
const trash = Symbol.for('trashList')
const record = path => files(path).map(([file, mode, count, , , bytes]) => [file, mode, count, bytes])
const leaf = (path, name, action, isLink) => ({
  action, ideal: { path: resolve(path, 'node_modules', name), top: { path }, isLink },
})

const trial = (index, mask, kind) => async (Api, trace) => {
  const root = resolve('case-' + index)
  const here = mask & 1 ? resolve(root, 'ws') : root
  const dir = resolve(here, 'node_modules')
  const cases = [
    {}, { node_modules: {} }, { node_modules: { old: { keep: 'initial' } } },
    { node_modules: { old: 'existing' } }, { node_modules: { old: ['../target'] }, target: {} },
    { node_modules: { '@s': 'old' } }, { node_modules: { '@s': { entry: 'old' } } },
    { node_modules: { '@s': { entry: { keep: 'unchanged' } } } },
  ]
  write(here, cases[kind])
  const before = record(root)
  const arb = new Api({ path: root, offline: true })
  const subject = kind >= 5 ? '@s/entry' : 'old'
  const ready = leaf(here, subject, mask & 2 ? 'ADD' : 'CHANGE', !!(mask & 4))
  arb.diff = { leaves: [
    leaf(here, 'skip', 'REMOVE', false), ready, leaf(here, 'link', 'ADD', true),
    leaf(here, 'none', null, false),
  ] }
  if (mask & 8) {
    arb.diff.leaves.push(leaf(here, 'other/node_modules/nested', 'ADD', false))
  }
  const time = (event, name) => trace.push([event, name])
  process.on('time', time)
  const error = new Error('stop')
  if (mask & 16) {
    error.code = 'ESTRICTALLOWSCRIPTS'
  }
  try {
    trace.push(['before', before, dir])
    for (let i = 0; i < 2; ++i) {
      const result = await arb[create]()
      trace.push(['created', result, record(root), [...arb[trash]]])
    }
    assert.equal(await arb[undo](error).catch(e => e), error)
    return record(root)
  } finally {
    process.off('time', time)
    fs.rmSync(root, { recursive: true })
  }
}

// A controlled failure before any rename takes effect. Preserve the two
// outcomes separately, including the original implementation's rollback.
const failed = index => async (Api, trace) => {
  const path = write(resolve('failed-' + index), { node_modules: { x: 'initial' } })
  const arb = new Api({ path, offline: true })
  const error = new Error('rename not performed')
  arb.diff = { leaves: [leaf(path, 'x', 'ADD', false)] }
  arb[rename] = async (from, to) => {
    trace.push([from, to])
    throw error
  }
  try {
    const before = record(path)
    assert.equal(await arb[create]().catch(e => e), error)
    assert.deepEqual(record(path), before)
    trace.push([before, [...arb[trash]]])
    assert.equal(await arb[undo](error).catch(e => e), error)
    trace.push(record(path))
    return fs.existsSync(resolve(path, 'node_modules/x'))
  } finally {
    fs.rmSync(path, { recursive: true })
  }
}

const tests = async (compare, protect, contrast) => {
  let index = 0
  for (let kind = 0; kind < 8; ++kind) {
    for (let mask = 0; mask < 32; ++mask) {
      const { state } = await compare(trial(index++, mask, kind))
      assert(!state.error)
    }
  }
  const { js, candidate } = await contrast(failed(index++))
  assert.deepEqual(js.state.value, ['boolean', false])
  assert.deepEqual(candidate.state.value, ['boolean', true])
  assert.deepEqual(candidate.effects.at(-1), candidate.effects.at(-2)[0])
  for (const bad of [1, false, [], ['links', null], ['links', [0]], ['path', false], {}]) {
    const { state } = await protect(() => call('arb.reifySparse', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-sparse', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
