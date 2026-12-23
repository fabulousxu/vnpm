'use strict'

const t = require('tap')
const { join } = require('node:path')
const discover = require('../vnpm-adapter/workspaces/arb-workspace-disk.cjs')
const Arborist = require('../vnpm-adapter/workspaces/arborist/lib/index.js')
const set = Symbol.for('setWorkspaces')

t.test('read paths, preserve existing members on empty discovery and report duplicates', async t => {
  const cwd = t.testdir({
    mods: { a: { 'package.json': '{}' }, b: { 'package.json': '{"name":"@org/b"}' }, blank: {} },
    dup: { 'package.json': '{"name":"a"}' },
    invalid: { 'package.json': 'bad' },
  })
  const arb = new Arborist({ path: cwd })
  const node = { path: cwd, package: { workspaces: ['mods/b', 'mods/*'] } }
  t.equal(await arb[set](node), node)
  t.same([...node.workspaces], [['@org/b', join(cwd, 'mods/b')], ['a', join(cwd, 'mods/a')]])
  const kept = node.workspaces
  node.package = {}
  t.equal(await arb[set](node), node)
  t.equal(node.workspaces, kept)
  node.package.workspaces = ['mods/*', 'dup']
  await t.rejects(arb[set](node), { code: 'EDUPLICATEWORKSPACE' })
  t.equal(node.workspaces, kept)
  await t.rejects(discover({ cwd, pkg: { workspaces: ['invalid'] } }), { code: 'EJSONPARSE' })
  await t.rejects(discover(), { code: 'EMAPWORKSPACESPKG' })
  const opts = { pkg: {} }
  t.equal((await discover(opts)).size, 0)
  t.equal(opts.cwd, process.cwd())
  const filtered = await discover({ cwd, pkg: { workspaces: ['mods/*'] }, ignore: ['mods/a'] })
  t.same([...filtered.keys()], ['@org/b'])
})
