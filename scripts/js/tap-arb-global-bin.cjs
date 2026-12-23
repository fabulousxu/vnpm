'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const bin = require('../vnpm-adapter/workspaces/arb-global-bin.cjs')
const retire = require('../vnpm-adapter/workspaces/arborist/lib/retire-path.js')
const start = Symbol.for('retireShallowNodes')
const restore = Symbol.for('rollbackCreateSparseTree')
const move = Symbol.for('renamePath')
const mark = Symbol.for('addNodeToTrashList')
const clean = Symbol.for('removeTrash')
const trash = Symbol.for('trashList')

const fixture = t => {
  const prefix = t.testdir({ bin: { keep: 'retained' }, lib: { node_modules: {
    demo: { command: 'data' }, other: { command: 'original' },
  } } })
  const path = resolve(prefix, 'lib')
  const arb = new Arborist({ path, global: true, offline: true, ignoreScripts: true })
  const original = resolve(prefix, 'bin/demo')
  const retired = retire(original)
  const dir = resolve(path, 'node_modules/demo')
  const node = { path: dir, binPaths: [original], globalTop: true }
  const link = '../lib/node_modules/demo/command'
  fs.symlinkSync(link, original)
  arb.diff = { children: [{ action: 'REMOVE', actual: node }] }
  return { prefix, arb, dir, original, retired, node, link }
}

t.test('global removal tracks matching siblings and restores the old link', async t => {
  const { arb, dir, original, retired, link } = fixture(t)
  await arb[start]()
  t.ok(arb[trash].has(retired))
  t.equal(fs.readlinkSync(retired), link)
  t.notOk(fs.lstatSync(original, { throwIfNoEntry: false }))
  fs.symlinkSync(link, original)
  const failure = new Error('interrupt')
  t.equal(await arb[restore](failure).catch(error => error), failure)
  t.equal(fs.readlinkSync(original), link)
  t.equal(fs.readFileSync(resolve(dir, 'command'), 'utf8'), 'data')
  t.notOk(fs.lstatSync(retired, { throwIfNoEntry: false }))
})

t.test('remove retired and optional links without following them', async t => {
  const { prefix, arb, original, retired, node } = fixture(t)
  await arb[start]()
  await arb[clean]()
  await arb[clean]()
  t.notOk(fs.lstatSync(retired, { throwIfNoEntry: false }))
  fs.symlinkSync('../lib/node_modules/demo/command', original)
  arb[mark](node, false)
  await arb[clean]()
  t.notOk(fs.lstatSync(original, { throwIfNoEntry: false }))
  t.equal(fs.readFileSync(resolve(prefix, 'bin/keep'), 'utf8'), 'retained')
  fs.unlinkSync(resolve(prefix, 'bin/keep'))
  fs.rmdirSync(resolve(prefix, 'bin'))
  await arb[clean]()
})

t.test('only a registered pair can move between its own two names', async t => {
  const { arb, node, original, retired, link } = fixture(t)
  const bad = { code: 'EUNSAFEPATH' }
  await t.rejects(arb[move](original, retired), bad)
  arb[mark](node, false)
  await t.rejects(arb[move](original, retired), bad)
  arb[mark](node, true)
  await t.rejects(arb[move](original, original + '.other'), bad)
  fs.writeFileSync(retired, 'existing')
  await t.rejects(arb[move](original, retired), bad)
  t.equal(fs.readlinkSync(original), link)
  t.equal(fs.readFileSync(retired, 'utf8'), 'existing')
  fs.unlinkSync(retired)
  fs.unlinkSync(original)
  t.equal(await arb[move](original, retired), null)
  fs.writeFileSync(original, 'not a link')
  await t.rejects(arb[move](original, retired), bad)
  t.equal(fs.readFileSync(original, 'utf8'), 'not a link')
})

t.test('noncanonical locations and foreign global commands stay unchanged', async t => {
  const { arb, dir, original, retired } = fixture(t)
  const state = { globalBins: new Map() }
  t.throws(() => bin.register(arb, state, dir, original + '/../demo', retired), { code: 'EUNSAFEPATH' })
  t.equal(state.globalBins.size, 0)
  bin.register(arb, state, dir, original, retired)
  const entry = state.globalBins.get(original)
  fs.unlinkSync(original)
  fs.symlinkSync('../lib/node_modules/other/command', original)
  await t.rejects(bin.remove(arb, entry, original), { code: 'EUNSAFEPATH' })
  await t.rejects(bin.move(arb, entry, original, retired), { code: 'EUNSAFEPATH' })
  t.equal(fs.readlinkSync(original), '../lib/node_modules/other/command')
  t.equal(fs.readFileSync(original, 'utf8'), 'original')
})
