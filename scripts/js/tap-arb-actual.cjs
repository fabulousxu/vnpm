'use strict'

const t = require('tap')
const fs = require('node:fs')
const Arborist = require('../vnpm-adapter/workspaces/arborist/lib/index.js')

t.test('one scan under concurrent requests, both extensions and an explicit opt-out', async t => {
  const pkg = JSON.stringify({ name: 'p', packageExtensions: { x: { optionalDependencies: { b: '2' } } } })
  const child = JSON.stringify({ name: 'x', version: '1.0.0' })
  const path = t.testdir({
    'package.json': pkg,
    '.npm-extension.cjs': 'exports.transformManifest = () => ({ dependencies: { a: "1" } })',
    node_modules: { x: { 'package.json': child }, skip: { 'package.json': '{}' } },
  })
  const arb = new Arborist({ path, forceActual: true })
  const reads = []
  const pending = arb.loadActual({ filter: (node, name) => { reads.push(name); return name === 'x' } })
  t.equal(arb.actualTree, undefined)
  const [tree, other] = await Promise.all([pending, arb.loadActual({ filter: () => false })])
  t.equal(tree, other)
  t.equal(arb.virtualTree, undefined)
  t.equal(arb.actualTree, tree)
  t.equal(await arb.loadActual(), tree)
  t.same(reads, ['skip', 'x'])
  t.equal(tree.children.size, 1)
  const x = tree.children.get('x')
  t.equal(x.edgesOut.get('a').spec, '1')
  t.equal(x.edgesOut.get('b').spec, '2')
  t.ok(x.npmExtensionApplied)
  t.ok(x.packageExtensionsApplied)
  t.equal(fs.readFileSync(path + '/node_modules/x/package.json', 'utf8'), child)
  const fresh = await new Arborist({ path, ignoreExtension: true }).loadActual()
  t.equal(fresh.children.get('x').edgesOut.has('a'), false)
  t.equal(fresh.children.get('x').edgesOut.has('b'), true)
})

t.test('failed API reads reach all callers and never publish a partial tree', async t => {
  const failure = Object.assign(new Error('session'), { code: 'EAPIPROCESS' })
  const Mock = t.mock('../vnpm-adapter/workspaces/arborist/lib/arborist/index.js', {
    '../vnpm-adapter/workspaces/arb-manifest.cjs': { normalize: async () => { throw failure } },
  })
  const arb = new Mock({ path: t.testdir({ 'package.json': '{}' }) })
  await t.rejects(arb.loadActual(), { code: failure.code })
  await t.rejects(arb.loadActual(), { message: failure.message })
  t.equal(arb.actualTree, undefined)
})
