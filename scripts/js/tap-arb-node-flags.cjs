'use strict'

const t = require('tap')
const Flags = require('../vnpm-adapter/workspaces/arb-node-flags.cjs')
const reset = require('../vnpm-adapter/workspaces/arborist/lib/reset-dep-flags.js')

t.test('project link and workspace classification, resets and lazy omission', t => {
  const root = new Flags()
  root.root = root
  root.edgesOut = new Map()
  const node = new Flags()
  node.root = root
  node.packageName = 'x'
  node.top = node
  t.ok(root.isRoot)
  t.notOk(root.isWorkspace)
  t.notOk(node.isWorkspace)
  root.edgesOut.set('x', { type: 'workspace', to: null })
  t.equal(node.isWorkspace, null)
  root.edgesOut.set('x', { type: 'workspace', to: node })
  t.ok(node.isWorkspace)
  t.notOk(node.shouldOmit(new Set()))
  node.unsetDepFlags()
  const all = new Set(['peer', 'dev', 'optional'])
  t.notOk(node.shouldOmit(all))
  node.devOptional = true
  t.ok(node.shouldOmit(all))
  t.notOk(node.shouldOmit(new Set(['dev'])))
  node.dev = true
  t.ok(node.shouldOmit(all))
  node.dev = false
  node.optional = true
  t.ok(node.shouldOmit(all))
  const other = new Flags()
  reset({ inventory: new Map([['', root], ['x', node], ['y', other]]) })
  t.ok(other.extraneous)
  t.ok(node.shouldOmit(all))
  node.package = {}
  t.notOk(node.hasInstallScript)
  node.package.scripts = { postinstall: 'declared' }
  t.ok(node.hasInstallScript)
  root.target = node
  t.ok(node.isProjectRoot)
  t.end()
})
