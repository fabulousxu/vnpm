'use strict'

const t = require('tap')
const Place = require('../vnpm-adapter/workspaces/arborist/lib/place-dep.js')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')

t.test('an installed dependency may skip search, but explicit updates still replace', t => {
  const root = new Node({ path: '/project', pkg: { name: 'p', dependencies: { x: '*' } } })
  const installed = new Node({ parent: root, pkg: { name: 'x', version: '1.0.0' } })
  const edge = root.edgesOut.get('x')
  const dep = new Node({ pkg: { name: 'x', version: '2.0.0' } })
  const options = { edge, dep, updateNames: [] }
  const skipped = new Place(options)
  t.equal(skipped.current, installed)
  t.equal(skipped.checks.size, 0)
  t.equal(skipped.placed, null)
  t.equal(skipped.top, skipped)
  const updated = new Place({ ...options, updateNames: ['x'] })
  t.equal(updated.placed.version, '2.0.0')
  t.equal(updated.placed.parent, root)
  t.equal(updated.current, installed)
  t.equal(updated.oldDep, installed)
  t.equal(updated.checks.size, 1)
  t.strictSame(updated.allChildren, [])
  t.end()
})

t.test('placed clone retains both extension records by identity', t => {
  const root = new Node({ path: '/p', pkg: { name: 'p', dependencies: { x: '*' } } })
  const edge = root.edgesOut.get('x')
  const packageExtensionsApplied = ['x@1']
  const npmExtensionApplied = { name: 'x', version: '1.0.0' }
  const dep = new Node({ pkg: { name: 'x', version: '1.0.0' }, packageExtensionsApplied, npmExtensionApplied })
  const result = new Place({ edge, dep, updateNames: [] })
  t.not(result.placed, dep)
  t.equal(edge.to, result.placed)
  t.equal(result.placed.packageExtensionsApplied, packageExtensionsApplied)
  t.equal(result.placed.npmExtensionApplied, npmExtensionApplied)
  t.end()
})
