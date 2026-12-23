'use strict'

const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist/lib/index.js')

t.test('restore local metadata, cache identity and read-only inputs', async t => {
  const lock = { lockfileVersion: 3, packages: {
    '': { name: 'project', dependencies: { x: 'file:../x' } },
    'node_modules/x': { resolved: 'x', link: true },
    x: { name: 'x', version: '1.0.0', dev: true },
  } }
  const path = t.testdir({ 'package-lock.json': JSON.stringify(lock), 'package.json': '{',
    x: { 'package.json': '{"name":"x","version":"2.0.0"}' } })
  const arb = new Arborist({ path })
  const root = await arb.loadVirtual()
  t.equal(root.package.name, 'project')
  t.equal(root.children.get('x').target.package.version, '2.0.0')
  t.equal(await arb.loadVirtual({ root: {} }), root)
  t.same(require(path + '/package-lock.json'), lock)
})

t.test('missing manifest for a link target and missing lock root', async t => {
  const lock = { lockfileVersion: 3, packages: {
    'node_modules/y': { link: true, resolved: 'local' },
    local: { name: 'y', version: '3.0.0' },
  } }
  const path = t.testdir({ 'package-lock.json': JSON.stringify(lock) })
  const tree = await new Arborist({ path }).loadVirtual()
  t.equal(tree.children.get('y').target.package.version, '3.0.0')
})

t.test('do not use fallback data on a failed session', async t => {
  const failure = Object.assign(new Error('closed'), { code: 'EAPIPROCESS' })
  const Mock = t.mock('../vnpm-adapter/workspaces/arborist/lib/arborist/index.js', {
    '../vnpm-adapter/workspaces/arb-manifest.cjs': { normalize: async () => { throw failure } },
  })
  const path = t.testdir({ 'package-lock.json': '{"lockfileVersion":3,"packages":{"":{}}}' })
  await t.rejects(new Mock({ path }).loadVirtual(), { code: 'EAPIPROCESS', message: 'closed' })
})
