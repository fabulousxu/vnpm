'use strict'

const t = require('tap')
const { inspect } = require('node:util')
const printable = require('../vnpm-adapter/workspaces/arborist/lib/printable.js')

const node = (name, props = {}) => ({
  name, path: name, realpath: name, location: name, edgesIn: new Set(), edgesOut: new Map(),
  fsChildren: new Set(), children: new Map(), ...props,
})

t.test('one visited array for all siblings and link targets', t => {
  const dep = node('b', { devOptional: true, inDepBundle: true, getBundler: () => root,
    error: { code: 'BROKEN', hidden: 1 }, errors: [{ code: 'E', path: '/app/b', stack: '' }] })
  const root = node('root', { packageName: 'different', version: '1.2.3', resolved: null })
  const link = node('a', { isLink: true, target: null, sourceReference: root })
  root.fsChildren.add(dep).add(link)
  root.children.set('b', dep).set('a', link)
  dep.children.set('root', root)
  const seen = []
  const tree = printable(root, seen)
  t.equal(seen.length, 3)
  t.equal(seen[1], link)
  t.equal(seen[2], dep)
  const [l, b] = [...tree.fsChildren]
  t.equal(l.target, null)
  t.same(Object.keys(l).includes('sourceReference'), false)
  t.same(Object.keys(tree.children.get('a')), ['location'])
  t.equal(tree.children.get('a').constructor, l.constructor)
  t.equal(b.bundler, 'root')
  t.same(b.errors, [{ code: 'E', path: '/app/b' }])
  t.same(b.error, { code: 'BROKEN' })
  t.equal(b.devOptional, true)
  t.same(Object.keys(b.children.get('root')), ['location'])
  const full = node('test', { peer: 1, devOptional: true, optional: true, dev: true,
    package: { bundleDependencies: ['c'] }, workspaces: new Map() })
  t.equal(printable(full).devOptional, undefined)
  t.equal(printable(full).peer, true)
  full.dev = false
  t.equal(printable(full).devOptional, undefined)
  t.end()
})

t.test('custom inspection uses the current values of the edge copy', t => {
  const root = node('r')
  const edge = { type: 'peer', name: 'dep', spec: '2', rawSpec: '', peerConflicted: true,
    from: { location: '' }, to: { location: 'x' }, error: 'INVALID' }
  const other = { type: 'dev', name: 'p', spec: '1', rawSpec: '1', from: { location: 'z' } }
  root.edgesOut.set('p', other).set('dep', edge)
  root.edgesIn.add(other).add(edge)
  const output = printable(root)
  t.equal(inspect(output.edgesOut.get('dep')), '{ peer dep@* overridden:2 -> x INVALID peerConflicted }')
  t.equal(inspect(output.edgesOut.get('p')), '{ dev p@1 }')
  t.equal(inspect([...output.edgesIn][0]), '{ "" peer dep@* INVALID peerConflicted }')
  t.equal(inspect([...output.edgesIn][1]), '{ z dev p@1 }')
  const e = output.edgesOut.get('dep')
  e.to = null
  e.override = ''
  t.equal(inspect(e), '{ peer dep@* INVALID peerConflicted }')
  t.end()
})
