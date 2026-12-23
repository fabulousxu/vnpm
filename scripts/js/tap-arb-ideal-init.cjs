'use strict'

const t = require('tap')
const { join } = require('node:path')
const Arb = require('../vnpm-adapter/workspaces/arborist/lib/index.js')
const prepare = require('../vnpm-adapter/workspaces/arb-ideal-settings.cjs')
const { DepsQueue } = require('../vnpm-adapter/workspaces/arb-ideal-queue.cjs')
const init = require('../vnpm-adapter/workspaces/arb-ideal-init.cjs')
const load = async (path, options = {}) => {
  const arb = new Arb({ path, offline: true, ...options })
  const state = { depsQueue: new DepsQueue() }
  prepare(arb, state)
  const root = await init(arb, state)
  t.equal(root, arb.idealTree)
  t.equal(arb.virtualTree, null)
  t.equal(arb.actualTree, undefined)
  return { root, queue: state.depsQueue }
}

t.test('existing tree, empty reset and named global update', async t => {
  const project = {
    'package.json': '{"name":"p","dependencies":{"q":"2"}}',
    node_modules: { q: { 'package.json': '{"name":"q","version":"1.0.0"}' } },
  }
  const path = t.testdir({ project, link: t.fixture('symlink', 'project'), empty: {},
    bad: { 'package.json': '{' } })
  const cwd = join(path, 'project')
  const { root, queue } = await load(cwd)
  t.equal(root.children.get('q').version, '1.0.0')
  t.equal(root.meta.loadedFromDisk, true)
  t.equal(root.meta.originalLockfileVersion, 3)
  t.equal(queue.pop(), root)
  const adopted = await load(cwd, { lockfileVersion: 2 })
  t.equal(adopted.root.children.get('q').version, '1.0.0')
  t.equal(adopted.root.meta.loadedFromDisk, true)
  t.equal(adopted.root.meta.originalLockfileVersion, 2)
  t.equal(adopted.root.meta.lockfileVersion, 2)
  const { root: linked } = await load(join(path, 'link'), { lockfileVersion: 2 })
  t.ok(linked.isLink)
  t.equal(linked.target.root, linked)
  t.equal(linked.meta.lockfileVersion, 2)
  t.equal((await load(cwd, { update: true })).root.children.size, 0)
  t.equal((await load(cwd, { packageLock: false })).root.children.size, 1)
  t.equal((await load(cwd, { global: true, update: true })).root.children.size, 0)
  t.equal((await load(cwd, { global: true, update: ['q'] })).root.children.size, 1)
  t.equal((await load(join(path, 'empty'))).root.children.size, 0)
  await t.rejects(load(join(path, 'bad')), { code: 'EJSONPARSE' })
  await t.rejects(load(join(path, 'absent')), { code: 'ENOENT' })
})

t.test('present lock wins and global metadata never replaces it', async t => {
  const pkg = { name: 'root', dependencies: { x: '*' } }
  const path = t.testdir({
    'package.json': JSON.stringify(pkg, null, 4),
    'package-lock.json': JSON.stringify({ lockfileVersion: 3, packages: {
      '': pkg, 'node_modules/x': { version: '1.2.3' },
    } }),
  })
  const { root, queue } = await load(path)
  t.equal(root.children.get('x').version, '1.2.3')
  t.equal(root.meta.indent, '    ')
  t.equal(queue.length, 0)
  const { root: global } = await load(path, { global: true, rm: ['x'] })
  t.equal(global.children.size, 0)
  t.same(global.package.dependencies, {})
})
