'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const { IsolatedNode, IsolatedLink } = require('../vnpm-adapter/workspaces/arborist/lib/isolated-classes.js')

t.test('isolated node allocates its own indexes, wrappers and link references', t => {
  const root = new IsolatedNode({ location: '', path: '/root', package: { version: '1.0.0' } })
  root.root = root
  const link = new IsolatedLink({ parent: root, root, target: root, isStoreLink: 1, isInStore: 1,
    path: '/root/node_modules/example', realpath: 'store/./example',
    package: { name: 'demo', scripts: { postinstall: 'sample' } } })
  root.children.set('Demo', link)
  t.equal(root.children.get('demo'), link)
  t.equal(link.children.size, 0)
  t.equal(root.realpath, root.path)
  t.equal(link.realpath, resolve('store/example'))
  t.equal(root.target, root)
  root.target = link
  t.equal(root.target, root)
  t.equal(link.target, root)
  link.target = null
  t.equal(link.target, null)
  t.ok(root.isRoot)
  t.ok(root.isTop)
  t.notOk(link.isRoot)
  t.notOk(link.isTop)
  t.notOk(root.hasInstallScript)
  t.ok(link.hasInstallScript)
  t.equal(root.packageName, null)
  t.equal(root.version, '1.0.0')
  t.equal(link.packageName, 'demo')
  t.equal(link.isInStore, true)
  t.equal(link.isStoreLink, true)
  t.equal(new IsolatedLink({ realpath: '/test' }).isStoreLink, false)
  for (const n of [root, link]) {
    t.notOk(n.isProjectRoot)
    t.notOk(n.inDepBundle)
    t.notOk(n.global)
    t.notOk(n.globalTop)
    t.equal(n.getBundler(), null)
  }
  t.throws(() => new IsolatedLink({}), TypeError)
  t.end()
})
