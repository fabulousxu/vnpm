'use strict'

const t = require('tap')
const inject = require('./fixtures/vnpm-inject.cjs')
const load = enabled => inject('arborist/lib/tree-check.js', {
  'arborist/lib/debug.js': fn => enabled && fn(),
})
const subject = load(true)
const node = path => ({
  path, realpath: path, location: path.slice(1), inventory: new Set(), edgesOut: new Map(),
  linksIn: new Set(), children: new Map(), fsChildren: new Set(), tops: new Set(),
})
const pair = () => {
  const root = node('/')
  root.root = root
  root.isRoot = root.isTop = true
  root.inventory.add(root)
  const child = node('/child')
  child.root = root
  child.parent = root
  child.target = child
  root.inventory.add(child)
  root.children.set('child', child)
  return { root, child }
}

t.test('debug activation, cycles, pending nodes and unreachable members', t => {
  const disabled = load(false)
  const stub = { get path () { throw new Error('disabled path') } }
  t.equal(disabled(stub), stub)
  for (const tree of [{}, { root: {} }]) {
    t.equal(subject(tree), tree)
  }
  const { root, child } = pair()
  root.linksIn.add(child)
  root.fsChildren.add({ then () {} })
  root.tops.add(root)
  t.equal(subject(root), root)
  t.equal(subject(child), child)
  const extra = node('/other')
  root.inventory.add(extra)
  t.equal(subject(root, false), root)
  t.throws(() => subject(root), { message: 'unreachable in inventory', location: 'other' })
  t.end()
})

t.test('first failure and associated diagnostics', t => {
  const { root, child } = pair()
  const failure = (message, extra = {}) => t.throws(() => subject(root), {
    message, via: '/', viaType: 'children', log: Array, ...extra,
  })
  child.root = node('/other')
  child.isRoot = true
  failure('double root')
  child.isRoot = false
  failure('node from other root in tree', { otherRoot: '/other' })
  child.root = null
  failure('node from other root in tree', { otherRoot: null })
  child.root = root
  child.inventory.add(root)
  failure('non-root has non-zero inventory', { inventory: [['/', '']] })
  child.inventory.clear()
  root.inventory.delete(child)
  failure('not in inventory')
  child.dummy = true
  child.edgesOut.set('a', { dev: true, type: 'dev', name: 'a', spec: '*', error: 'MISSING' })
  failure('dev edges on non-top node', { devEdges: [['dev', 'a', '*', 'MISSING']] })
  child.isTop = true
  child.path = root.path
  failure('node with same path as root')
  root.isLink = true
  failure('non-link with mismatched path/realpath', { realpath: '/child' })
  child.isLink = true
  t.equal(subject(root), root)
  t.end()
})
