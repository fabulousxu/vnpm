'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const sparse = require('../vnpm-adapter/workspaces/arb-reify-sparse.cjs')
const inject = require('./fixtures/vnpm-inject.cjs')
const create = Symbol.for('createSparseTree')
const undo = Symbol.for('rollbackCreateSparseTree')
const restore = Symbol.for('rollbackRetireShallowNodes')
const rename = Symbol.for('renamePath')
const trash = Symbol.for('trashList')
const strict = () => Object.assign(new Error('rejected'), { code: 'ESTRICTALLOWSCRIPTS' })

const make = (path, names) => {
  const arb = new Arborist({ path, offline: true })
  const leaf = (name, action = 'ADD', isLink = false) =>
    ({ action, ideal: { path: resolve(path, 'node_modules', name), isLink, top: { path } } })
  arb.diff = { leaves: [
    ...names.map(name => leaf(name)), leaf('skipped', 'REMOVE'), leaf('link', 'CHANGE', true),
  ] }
  return arb
}

t.test('shared parent, conflicting entries, previously existing folders and repeat', async t => {
  const path = t.testdir({ node_modules: { saved: { keep: 'ok' }, '@scope': 'old' } })
  const arb = make(path, ['@scope/a', '@scope/b', 'saved'])
  const dir = resolve(path, 'node_modules')
  await arb[create]()
  await arb[create]()
  t.same(fs.readdirSync(dir).sort(), ['@scope', 'saved', ...[...arb[trash]].map(p => p.split('/').pop())].sort())
  t.same(fs.readdirSync(resolve(dir, '@scope')).sort(), ['a', 'b'])
  t.equal(arb[trash].size, 1)
  const error = strict()
  t.equal(await arb[undo](error).catch(e => e), error)
  t.equal(fs.readFileSync(resolve(dir, '@scope'), 'utf8'), 'old')
  t.same(fs.readdirSync(dir).sort(), ['@scope', 'saved'])
  t.equal(fs.readFileSync(resolve(dir, 'saved/keep'), 'utf8'), 'ok')
})

t.test('only remove the top created by this call, ignoring missing directories', async t => {
  const path = t.testdir()
  const arb = make(path, ['new/node_modules/child', 'other'])
  await arb[create]()
  const error = new Error('stop')
  t.equal(await arb[undo](error).catch(e => e), error)
  t.same(fs.readdirSync(path), [])
  t.equal(await arb[undo](error).catch(e => e), error)
})

t.test('a failed move leaves an existing file outside the cleanup list', async t => {
  const path = t.testdir({ node_modules: { x: 'keep' } })
  const arb = make(path, ['x'])
  const cause = new Error('busy')
  arb[rename] = async () => { throw cause }
  t.equal(await arb[create]().catch(e => e), cause)
  t.equal(await arb[undo](cause).catch(e => e), cause)
  t.equal(fs.readFileSync(resolve(path, 'node_modules/x'), 'utf8'), 'keep')
})

t.test('link cleanup order, missing parents and strict failure details', async t => {
  const path = t.testdir({ node_modules: { sub: {}, keep: {} } })
  const arb = make(path, [])
  const paths = ['z', 'sub/long', 'a', 'gone/p', 'sub/b'].map(k => resolve(path, 'node_modules', k))
  const failures = []
  const busy = new Error('busy')
  const impl = inject('arb-reify-sparse.cjs', {
    'node:fs/promises': { rm: async entry => {
      failures.push(entry.split('/').pop())
      throw busy
    } },
  })
  const state = { createdLinks: new Set(paths), sparseRoots: new Set(), retiredPaths: {} }
  let errors
  arb[restore] = (error, list) => {
    errors = list
    throw error
  }
  const cause = strict()
  t.equal(await impl.rollback(arb, state, cause).catch(e => e), cause)
  t.same(failures, ['long', 'b', 'z', 'a'])
  t.same(errors.map(e => e.cause), [busy, busy, busy, busy])
  t.same(errors.map(e => e.message), [1, 4, 0, 2].map(i => 'Failed to remove ' + paths[i]))
  const ordinary = new Error('ordinary')
  state.retiredPaths[resolve(path, 'node_modules/keep')] = 'old'
  t.equal(await impl.rollback(arb, state, ordinary).catch(e => e), ordinary)
  t.same(errors, [])
  t.same(failures, ['long', 'b', 'z', 'a', 'keep'])
})

t.test('parent observation errors are propagated', async t => {
  const path = t.testdir()
  const arb = make(path, ['pkg'])
  const failure = new Error('stat failed')
  const bad = inject('arb-reify-sparse.cjs', { 'node:fs': { lstatSync: () => { throw failure } } })
  const state = { sparseDirs: new Set() }
  t.equal(await bad.create(arb, state).catch(e => e), failure)
  t.equal(state.sparseDirs.size, 0)
  t.type(sparse.create, 'function')
})

t.test('rollback removes a partial root if a deeper mkdir fails', async t => {
  const path = t.testdir({ node_modules: { keep: 'original' } })
  const arb = make(path, ['@scope/name'])
  const { mkdir } = require('node:fs/promises')
  const calls = []
  const failure = new Error('mkdir failed')
  const paths = inject('arb-reify-path.cjs', {
    'node:fs/promises': { mkdir: async key => {
      calls.push(key.split('/').pop())
      if (calls.length === 2) {
        throw failure
      }
      return mkdir(key)
    } },
  })
  const impl = inject('arb-reify-sparse.cjs', { 'arb-reify-path.cjs': paths })
  const state = { sparseDirs: new Set(), sparseRoots: new Set(), retiredPaths: {} }
  t.equal(await impl.create(arb, state).catch(error => error), failure)
  t.strictSame(calls, ['@scope', 'name'])
  t.strictSame([...state.sparseRoots], [resolve(path, 'node_modules/@scope')])
  t.ok(fs.statSync(resolve(path, 'node_modules/@scope')).isDirectory())
  t.equal(await impl.rollback(arb, state, failure).catch(error => error), failure)
  t.strictSame(fs.readdirSync(resolve(path, 'node_modules')), ['keep'])
  t.equal(fs.readFileSync(resolve(path, 'node_modules/keep'), 'utf8'), 'original')
})

t.test('a global package is its own top before its first directory exists', async t => {
  const prefix = t.testdir({ lib: { 'unrelated': 'keep' }, bin: { demo: 'existing' } })
  const path = resolve(prefix, 'lib')
  const arb = new Arborist({ path, global: true, offline: true, ignoreScripts: true })
  const root = resolve(path, 'node_modules/@org/demo')
  const child = resolve(root, 'node_modules/dep')
  arb.diff = { leaves: [root, child].map(location => ({
    action: 'ADD', ideal: { path: location, top: { path: root } },
  })) }
  await arb[create]()
  t.ok(fs.statSync(root).isDirectory())
  t.ok(fs.statSync(child).isDirectory())
  const failure = new Error('rollback')
  t.equal(await arb[undo](failure).catch(error => error), failure)
  t.strictSame(fs.readdirSync(path), ['unrelated'])
  t.equal(fs.readFileSync(resolve(prefix, 'bin/demo'), 'utf8'), 'existing')
})

t.test('an unrelated global top cannot authorize edits to another package', async t => {
  const path = t.testdir({ node_modules: { other: 'keep' } })
  const arb = new Arborist({ path, global: true, offline: true, ignoreScripts: true })
  arb.diff = { leaves: [{ action: 'ADD', ideal: {
    path: resolve(path, 'node_modules/other'), top: { path: resolve(path, 'node_modules/dep') },
  } }] }
  await t.rejects(arb[create](), { code: 'EUNSAFEPATH' })
  t.equal(fs.readFileSync(resolve(path, 'node_modules/other'), 'utf8'), 'keep')
  t.equal(arb[trash].size, 0)
})
