'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const finish = require('../vnpm-adapter/workspaces/arb-reify-finish.cjs')
const trash = Symbol.for('trashList')

const project = (path, options = {}) => {
  const make = () => {
    const tree = new Arborist.Node({ path, pkg: { name: 'app', version: '1.0.0' } })
    const meta = new Arborist.Shrinkwrap({ path })
    meta.reset()
    tree.meta = meta
    return tree
  }
  const arb = new Arborist({ path, offline: true, idealTree: make(), actualTree: make(), ...options })
  arb.addTracker('reify')
  return arb
}
const item = (parent, name) => new Arborist.Node({ parent, name, pkg: { name, version: '1.0.0' } })

t.test('filtered publication restores unchanged packages and discards only uninstalled ideals', async t => {
  const path = t.testdir()
  const arb = project(path, { dryRun: true })
  const { actualTree: old, idealTree: tree } = arb
  const restored = item(old, 'shared')
  const excluded = item(old, 'excluded')
  const extra = item(old, 'extra')
  item(tree, 'shared')
  const selected = item(tree, 'chosen')
  const detached = item(tree, 'missing')
  const inert = item(tree, 'inert')
  inert.inert = true
  const removed = item(tree, 'removed')
  const top = new Arborist.Node({ root: tree, path: resolve(path, 'top'), pkg: { name: 'top' } })
  const member = root => new Arborist.Node({ root, path: resolve(path, 'ws'), pkg: { name: 'workspace' } })
  const oldTarget = member(old)
  const link = new Arborist.Link({ parent: old, target: oldTarget, name: 'ws' })
  const target = member(tree)
  const keep = new Arborist.Link({ parent: tree, target, name: 'ws' })
  arb[trash].add(removed.path)
  arb.diff = { filterSet: new Set([old, tree, selected, link, excluded]), children: [] }
  const result = await finish(arb, false)
  t.equal(result, tree)
  t.equal(arb.actualTree, result)
  t.equal(arb.idealTree, null)
  t.equal(tree.children.get('chosen'), selected)
  t.equal(tree.children.get('shared'), restored)
  t.equal(tree.children.get('extra'), extra)
  t.equal(tree.children.get('ws'), keep)
  t.equal(keep.target, target)
  t.not(tree.children.get('excluded'), excluded)
  t.not(detached.root, tree)
  t.not(top.root, tree)
  t.equal(inert.parent, null)
  t.equal(removed.parent, null)
  t.equal(tree.meta.hiddenLockfile, true)
  t.equal(tree.meta.lockfileVersion, 3)
  t.equal(tree.meta.filename, resolve(path, 'node_modules/.package-lock.json'))
})

t.test('write before running only own dependency hooks, resolve report last', async t => {
  const path = t.testdir()
  const arb = project(path)
  arb.diff = { filterSet: new Set(), children: [{}] }
  const marker = resolve(path, 'events')
  const scripts = Object.create({ dependencies: 'printf inherited >> events' })
  scripts.predependencies = 'printf pre >> events'
  scripts.postdependencies = 'printf post >> events'
  arb.idealTree.package.scripts = scripts
  arb.idealTree.meta.save = async () => {
    t.equal(arb.idealTree, null)
    t.notOk(fs.existsSync(marker))
    fs.writeFileSync(marker, 'save')
  }
  arb.auditReport = { then (resolve) {
    t.equal(fs.readFileSync(marker, 'utf8'), 'saveprepost')
    resolve('reviewed')
  } }
  await finish(arb, false)
  t.equal(arb.auditReport, 'reviewed')
  t.equal(arb.scriptsRun.size, 0)
  const failed = project(path)
  failed.diff = arb.diff
  failed.idealTree.package.scripts = scripts
  const error = new Error('save failed')
  failed.idealTree.meta.save = async () => { throw error }
  t.equal(await finish(failed, false).catch(e => e), error)
  t.equal(fs.readFileSync(marker, 'utf8'), 'saveprepost')
})

t.test('linked cache does not change the logical lock metadata', async t => {
  const path = t.testdir({ node_modules: {} })
  const arb = project(path)
  const meta = arb.idealTree.meta
  const original = meta.filename
  const root = { realpath: path, children: new Map(), fsChildren: new Set() }
  const result = await finish(arb, true, root)
  t.equal(result.meta, meta)
  t.equal(result.meta.filename, original)
  t.notOk(result.meta.hiddenLockfile)
  t.ok(fs.existsSync(resolve(path, 'node_modules/.package-lock.json')))
})

t.test('remove a selected orphan top, tolerate vanished trash and absent scripts', async t => {
  const path = t.testdir()
  const arb = project(path)
  const root = arb.idealTree
  const orphan = new Arborist.Node({ root, path: resolve(path, 'orphan'), pkg: { name: 'orphan' } })
  arb[trash].add(resolve(path, 'node_modules/vanished'))
  arb.diff = { filterSet: new Set([root, orphan]), children: [{}] }
  t.ok(root.tops.has(orphan))
  t.notOk(root.package.scripts)
  let saves = 0
  root.meta.save = async () => { saves++ }
  t.equal(await finish(arb, false), root)
  t.equal(saves, 1)
  t.notOk(root.tops.has(orphan))
  t.equal(orphan.root, orphan)
})
