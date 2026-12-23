'use strict'

const fs = require('node:fs')
const { resolve } = require('node:path')
const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')

t.test('reify from disk, publish the resulting tree and write both lockfiles', async t => {
  const path = t.testdir({
    'package.json': '{"name":"sample","version":"1.0.0","dependencies":{"lib":"file:lib"}}',
    lib: { 'package.json': '{"name":"lib","version":"1.2.0"}' },
  })
  const arb = new Arborist({ path, offline: true, ignoreScripts: true })
  const tree = await arb.reify()
  t.equal(arb.actualTree, tree)
  t.equal(arb.idealTree, null)
  t.equal(arb.auditReport.tree, tree)
  t.equal(arb.auditReport.size, 0)
  const child = tree.children.get('lib')
  t.ok(child.isLink)
  t.equal(child.target.version, '1.2.0')
  t.equal(fs.readlinkSync(resolve(path, 'node_modules/lib')), '../lib')
  for (const name of ['package-lock.json', 'node_modules/.package-lock.json']) {
    const lock = JSON.parse(fs.readFileSync(resolve(path, name), 'utf8'))
    t.equal(lock.lockfileVersion, 3)
    t.equal(lock.packages['node_modules/lib'].link, true)
    t.equal(lock.packages.lib.version, '1.2.0')
  }
})

t.test('public failure and report disabled', async t => {
  const path = t.testdir({ 'package.json': '{"name":"app"}' })
  const arb = new Arborist({ path, global: true, packageLockOnly: true })
  await t.rejects(arb.reify({}), { code: 'ESHRINKWRAPGLOBAL' })
  t.same(fs.readdirSync(path), ['package.json'])
  const local = new Arborist({ path, audit: false, offline: true, ignoreScripts: true })
  t.equal(await local.reify({ omit: ['dev'] }), local.actualTree)
  t.equal(local.auditReport, null)
})
