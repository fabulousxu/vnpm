'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const restore = require('../vnpm-adapter/workspaces/arb-reify-restore.cjs')
const retirePath = require('../vnpm-adapter/workspaces/arborist/lib/retire-path.js')
const retire = Symbol.for('retireShallowNodes')
const undo = Symbol.for('rollbackMoveBackRetiredUnchanged')
const restoreStep = Symbol.for('moveBackRetiredUnchanged')
const move = Symbol.for('moveContents')
const reify = Symbol.for('reifyNode')

const sample = t => {
  const path = t.testdir({
    node_modules: { parent: { node_modules: {
      '.bin': { tool: 'shim' }, one: { lib: { marker: 'preserved' }, node_modules: { extra: {} } },
      two: { file: 'file' },
    } } },
  })
  const base = resolve(path, 'node_modules/parent')
  const arb = new Arborist({ path, offline: true })
  const one = { path: resolve(base, 'node_modules/one'), package: { bin: { tool: 'x' } } }
  const two = { path: resolve(base, 'node_modules/two'), package: { bundleDependencies: ['dep'] } }
  const diff = { actual: { path: base, binPaths: [] }, action: 'CHANGE', unchanged: [one, two] }
  arb.diff = { children: [diff, { action: 'ADD' }] }
  return { arb, base, one, two, diff }
}

t.test('move unchanged contents including shims, then restore the original parent', async t => {
  const { arb, base, one, two } = sample(t)
  const file = resolve(one.path, 'lib/marker')
  const bin = resolve(base, 'node_modules/.bin/tool')
  const inode = fs.statSync(file).ino
  await arb[retire]()
  t.notOk(fs.existsSync(file))
  await arb[restoreStep]()
  t.equal(fs.statSync(file).ino, inode)
  t.equal(fs.readFileSync(bin, 'utf8'), 'shim')
  t.notOk(fs.existsSync(resolve(one.path, 'node_modules/extra')))
  t.ok(fs.statSync(resolve(two.path, 'node_modules')).isDirectory())
  const cause = new Error('stop')
  t.equal(await arb[undo](cause).catch(e => e), cause)
  t.equal(fs.statSync(file).ino, inode)
  t.equal(fs.readFileSync(bin, 'utf8'), 'shim')
  t.ok(fs.statSync(resolve(one.path, 'node_modules/extra')).isDirectory())
  t.notOk(fs.existsSync(resolve(two.path, 'node_modules')))
  t.notOk(fs.existsSync(retirePath(base)))
})

t.test('links, already supplied children and missing entries', async t => {
  const { arb, base, one, two, diff } = sample(t)
  const link = { path: resolve(base, 'node_modules/link'), isLink: true }
  diff.unchanged.push(link)
  const bypass = { path: resolve(base, 'node_modules/skip'), inDepBundle: true }
  diff.unchanged.push(bypass)
  const events = []
  two.inDepBundle = true
  one.package.bundleDependencies = []
  arb[reify] = async item => { t.equal(item, link); events.push('link') }
  arb[move] = async node => { events.push(node.path) }
  const retired = retirePath(base)
  const state = { bundleMissing: new Set([two]), retiredPaths: { [base]: retired } }
  await restore.start(arb, state)
  t.same(events.sort(), [one.path, two.path, 'link'].sort())
  t.same(state.retiredUnchanged[retired], [one, two])
})

t.test('strict rollback collects every failed child and keeps the build cause', async t => {
  for (const strict of [true, false]) {
    const { arb, one, two } = sample(t)
    await arb[retire]()
    await arb[restoreStep]()
    const error = Object.assign(new Error('stop'), { code: strict ? 'ESTRICTALLOWSCRIPTS' : 'EBUILD' })
    const cause = new Error('cannot restore child')
    arb[move] = () => Promise.reject(cause)
    const out = await arb[undo](error).catch(e => e)
    if (strict) {
      t.equal(out.code, 'EREIFYROLLBACK')
      t.equal(out.cause, error)
      t.same(out.errors.map(e => e.message), [one, two].map(n => 'Failed to restore ' + n.path))
      t.ok(out.errors.every(e => e.cause === cause))
    } else {
      t.equal(out, cause)
    }
  }
})

t.test('debug check for an unknown retirement and moving outside the project', async t => {
  const { arb, base, one } = sample(t)
  const debug = inject('arb-reify-restore.cjs', { 'arborist/lib/debug.js': fn => fn() })
  t.throws(() => debug.start(arb, { retiredPaths: {} }), { realFolder: base })
  await t.rejects(arb[move](one, resolve(arb.path, 'outside')), { code: 'EUNSAFEPATH' })
})
