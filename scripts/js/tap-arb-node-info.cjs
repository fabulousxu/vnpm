'use strict'

const t = require('tap')
const Info = require('../vnpm-adapter/workspaces/arb-node-info.cjs')(fn => fn())

t.test('identity, parent precedence, ancestor order, and folders', t => {
  const root = new Info()
  const link = new Info()
  const node = new Info()
  root.children = new Map([['sibling', link]])
  link.children = new Map()
  node.children = new Map()
  node.package = { name: 'actual', version: '1' }
  node.name = '@s/foo'
  node.realpath = '/dir/node_modules/@s/foo'
  root.package = {}
  root.name = 'fallback'
  root.isProjectRoot = true
  t.equal(root.packageName, null)
  t.equal(root.version, '')
  t.equal(root.pkgid, 'fallback@')
  root.package.name = 'project'
  t.equal(root.pkgid, 'project@')
  t.equal(node.packageName, 'actual')
  t.equal(node.version, '1')
  t.equal(node.pkgid, '@s/foo@npm:actual@1')
  t.equal(node.inNodeModules(), '/dir')
  node.name = 'foo'
  t.equal(node.inNodeModules(), false)
  node.realpath = '/dir/node_modules/foo'
  t.equal(node.inNodeModules(), '/dir')
  link.fsParent = root
  node.parent = link
  link.global = true
  node.global = false
  t.equal(node.depth, 1)
  t.equal(node.top, link)
  t.equal(link.fsTop, root)
  t.equal(link.globalTop, undefined)
  t.equal(node.resolve('sibling'), link)
  t.equal(node.resolve('missing'), null)
  t.throws(() => node.resolve(1), /non-string/)
  t.throws(() => node.resolve(''), /non-string/)
  t.strictSame([...node.ancestry()], [node, link, root])
  t.ok(node.isDescendantOf(root))
  t.notOk(root.isDescendantOf(node))
  node.global = true
  t.equal(node.globalTop, undefined)
  node.edgesIn = new Set()
  t.notOk(node.isRegistryDependency)
  node.edgesIn.add({ spec: '^1' })
  t.ok(node.isRegistryDependency)
  node.edgesIn.add({ spec: 'file:../local' })
  t.notOk(node.isRegistryDependency)
  t.end()
})
