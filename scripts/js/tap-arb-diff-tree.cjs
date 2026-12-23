'use strict'

const t = require('tap')
const Diff = require('../vnpm-adapter/workspaces/arborist/lib/diff.js')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')

t.test('inert and omitted children leave only removals', t => {
  const root = () => new Node({ path: '/p', pkg: { name: 'test' } })
  const actual = root()
  const ideal = root()
  const child = (parent, name) => new Node({ parent, name, pkg: { name, version: '1.0.0' } })
  const keep = child(actual, 'x')
  const omit = child(ideal, 'x')
  const added = child(ideal, 'y')
  const changed = child(ideal, 'z')
  omit.shouldOmit = set => set.has('skip')
  added.inert = true
  const omitSet = new Set(['skip'])
  const diff = Diff.calculate({ actual, ideal, omit: omitSet })
  t.equal(omit.inert, true)
  t.strictSame(diff.children.map(n => n.action), ['REMOVE', 'ADD'])
  t.equal(diff.children[0].actual, keep)
  t.equal(diff.children[1].ideal, changed)
  t.equal(diff.removed[0], keep)
  for (const [i, leaf] of diff.leaves.entries()) {
    t.equal(leaf, diff.children[i])
    t.equal(leaf.parent, diff)
    t.equal(leaf.omit, omitSet)
    t.equal(leaf.filterSet, diff.filterSet)
  }
  t.end()
})

t.test('flattened bundles transfer only bundled children', t => {
  const make = (path, isRoot = false) => ({
    path, isRoot, children: new Map(), fsChildren: new Set(), package: {}, binPaths: [],
  })
  const root = make('/', true)
  const ideal = make('/', true)
  const old = make('a')
  const fresh = make('a')
  const plain = make('b')
  const move = make('c')
  const absent = make('d')
  old.children.set('b', plain).set('c', move)
  move.inBundle = true
  absent.inDepBundle = true
  fresh.package.bundleDependencies = ['c']
  root.children.set('a', old)
  ideal.children.set('a', fresh).set('d', absent)
  const result = Diff.calculate({ actual: root, ideal })
  t.equal(move.parent, fresh)
  t.equal(plain.parent, undefined)
  t.equal(result.unchanged[0], fresh)
  t.equal(result.unchanged[1], absent)
  t.equal(result.children.length, 2)
  t.equal(Diff.calculate({}).action, 'REMOVE')
  t.end()
})
