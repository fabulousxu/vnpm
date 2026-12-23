'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { flatten, save } = require('../vnpm-adapter/workspaces/arb-reify-linked.cjs')
const { IsolatedNode, IsolatedLink } = require('../vnpm-adapter/workspaces/arborist/lib/isolated-classes.js')
const { call } = require('../vnpm-adapter/workspaces/arb-client.cjs')

t.test('use the matching target, skip stale paths and retain lookup by name', t => {
  const path = t.testdir({ target: {}, other: {} })
  const actual = new IsolatedNode({ path, package: {} })
  const original = new IsolatedNode({ path: resolve(path, 'nested'), package: {} })
  actual.children.set('workspace', original)
  actual.fsChildren.add(original)
  const node = new IsolatedNode({ path: resolve(path, 'target'), package: { name: 'pkg' } })
  const link = new IsolatedLink({
    path: resolve(path, 'link'), package: node.package, realpath: node.path, target: node, resolved: 'file:.store/item',
  })
  const missing = new IsolatedLink({ path: resolve(path, 'other'), realpath: resolve(path, 'missing'),
    target: node, package: node.package, resolved: 'file:.store/next' })
  fs.symlinkSync('target', link.path)
  const view = { children: new Map([[1, node], [2, link], [3, node], [4, missing]]) }
  const result = flatten(view, actual)
  t.equal(result.children.size, 2)
  t.equal(result.children.get(link.path).target, result.children.get(node.path))
  t.not(result.children.get(node.path), node)
  t.equal(result.children.get('workspace'), original)
  t.equal(result.inventory, actual.inventory)
  t.equal(result.edgesOut, actual.edgesOut)
  t.equal(result.fsChildren.size, 0)
  t.equal(actual.fsChildren.size, 1)
  fs.unlinkSync(link.path)
  fs.symlinkSync('other', link.path)
  t.equal(flatten(view, actual).children.size, 1)
  fs.unlinkSync(link.path)
  t.equal(flatten(view, actual).children.size, 1)
  t.end()
})

t.test('the hidden cache contains physical workspace and store nodes only', async t => {
  const path = t.testdir({ node_modules: {} })
  const root = new IsolatedNode({ path, package: {} })
  root.root = root
  const node = location => new IsolatedNode({ root, location,
    package: { name: 'pkg', version: '1.0.0' }, path: resolve(path, location), name: 'pkg' })
  const parent = 'node_modules/.store/@g/pkg@1-tag'
  const loc = parent + '/node_modules/pkg'
  root.children.set('alias', node(loc))
  root.children.set('hidden', Object.assign(node('w/node_modules/w'), { isUndeclaredWorkspaceLink: true }))
  root.children.set('top', node('node_modules/pkg'))
  root.fsChildren.add(node('w'))
  await save({ options: {} }, root)
  const data = JSON.parse(fs.readFileSync(resolve(path, 'node_modules/.package-lock.json')))
  t.equal(data.lockfileVersion, 3)
  t.same(data.packages[parent], {})
  t.equal(data.packages[loc].version, '1.0.0')
  t.same(Object.keys(data.packages).sort(), [parent, loc, 'node_modules/pkg', 'w'].sort())
  const lookup = loc => call('arb.reifyLinked', loc)
  t.equal(lookup(loc + '/.store/unclosed'), parent)
  t.equal(lookup(loc + '/.store/next/node_modules/dep'), loc + '/.store/next')
  t.equal(lookup(loc.replaceAll('/', '\\')), parent)
  t.equal(lookup('node_modules/.store/a\nb/node_modules/pkg'), null)
  t.equal(lookup('node_modules/.store//node_modules/x'), null)
})
