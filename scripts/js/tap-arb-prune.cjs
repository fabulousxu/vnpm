'use strict'

const fs = require('node:fs')
const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')

t.test('explicit prune removes a stale local package even with automatic pruning off', async t => {
  const path = t.testdir({
    'package.json': '{"name":"app"}',
    node_modules: { extra: { 'package.json': '{"name":"extra","version":"1.0.0"}' } },
  })
  const arb = new Arborist({ path, prune: false, offline: true, ignoreScripts: true })
  const result = await arb.prune()
  t.equal(result, arb.actualTree)
  t.equal(arb.idealTree, null)
  t.equal(result.children.size, 0)
  t.same(fs.readdirSync(path + '/node_modules'), ['.package-lock.json'])
  t.equal(arb.auditReport.tree, result)
})

t.test('prune stops at the first rejected load', async t => {
  const path = t.testdir()
  const arb = new Arborist({ path, offline: true, ignoreScripts: true, omit: ['dev'] })
  const error = new Error('load failed')
  arb.buildIdealTree = async options => {
    t.same(options.omit, ['optional'])
    t.equal(options.path, path)
    throw error
  }
  arb.reify = () => t.fail('unexpected write')
  t.equal(await arb.prune({ omit: ['optional'] }).catch(e => e), error)
  t.same(arb.options.omit, ['dev'])
  t.same(fs.readdirSync(path), [])
})
