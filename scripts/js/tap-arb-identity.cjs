'use strict'

const t = require('tap')
const { carryRegistryPackageNames: carry, getRegistryPackageNames: names } =
  require('../vnpm-adapter/workspaces/arborist/lib/registry-package-name.js')

t.test('all explicit alias targets survive root precedence', async t => {
  let reads = 0
  const from = { isProjectRoot: true, realpath: '/app', edgesOut: new Map(), errors: [] }
  const edge = { name: 'slot', valid: true, spec: 'npm:@s/a@1', from }
  const node = {
    get inDepBundle () { reads++; return false },
    edgesIn: [edge, { valid: false }, { valid: true, name: 'hidden', spec: '1' },
      { valid: true, name: 'peer', peer: true, spec: '2' },
      { valid: true, name: 'peer', peer: true, spec: 'npm:@x/b@2' }],
  }
  const target = {}
  carry(node, target)
  t.equal(reads, 1)
  t.same([...names(target)], ['@s/a', '@x/b'])
  const exposed = names(target)
  exposed.clear()
  exposed.add('@other/c')
  t.same([...names(target)], ['@s/a', '@x/b'])
  t.equal(reads, 1)
  const over = { ...edge, overrides: { keySpec: '1' }, rawSpec: 'npm:origin@1' }
  const fixture = { name: 'slot', version: '2.0.0', edgesIn: [over] }
  t.same([...names(fixture)], ['origin'])
  t.same([...names({ ...fixture, version: '1.0.0' })], ['@s/a'])
  t.same([...names({ ...fixture, version: '1.0.0', inDepBundle: true })], ['origin'])
})

t.test('unverifiable names never fall back to the reported package name', async t => {
  const slot = { name: 'untrusted', isRegistryDependency: true }
  const copied = { edgesIn: [{ name: 'other', valid: true, spec: '1' }] }
  for (const edgesIn of [undefined, {}, [], [{}], [{ valid: true, name: 'a', spec: 'file:b' }],
    [{ valid: true, spec: '*' }], [{ valid: true, name: 'a', spec: 'bad tag' }]]) {
    const node = { ...slot, edgesIn }
    t.equal(names(node), null)
    carry(node, copied)
    t.equal(names(copied), null)
  }
})
