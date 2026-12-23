'use strict'

const t = require('tap')
const { DepsQueue, seed } = require('../vnpm-adapter/workspaces/arb-ideal-queue.cjs')

t.test('stable ties and duplicate enqueue after the first removal', t => {
  const q = new DepsQueue()
  const nodes = ['z', 'é', 'e\u0301', 'b', 'a'].map(path => ({ path, depth: 1 }))
  const [z, accent, decomposed, b, a] = nodes
  for (const n of nodes) {
    q.push(n)
    q.push(n)
  }
  t.equal(q.length, 5)
  t.equal(q.pop(), a)
  z.depth = 0
  q.push(z)
  t.equal(q.pop(), b, 'duplicate leaves the previous order intact')
  q.push(a)
  t.equal(q.pop(), z, 'new entry forces sorting again')
  t.equal(q.pop(), a)
  t.equal(q.pop(), accent)
  t.equal(q.pop(), decomposed)
  t.equal(q.pop(), undefined)
  t.end()
})

t.test('missing peers, deferred invalid edges and a cycle', t => {
  const root = { path: '/p', depth: 0, edgesOut: new Map() }
  const child = { path: '/p/q', depth: 1, edgesOut: new Map() }
  root.edgesOut.set('q', { type: 'peerOptional', to: child, valid: false })
  root.edgesOut.set('s', { type: 'peerOptional', to: null,
    get valid () { throw new Error('unreachable') } })
  child.edgesOut.set('p', { type: 'prod', to: root, valid: true })
  child.edgesOut.set('s', { type: 'prod', to: null })
  for (const save of [false, true]) {
    for (const requestedTreeMutation of [false, true]) {
      const q = new DepsQueue()
      seed({ options: { save } }, { depsQueue: q, requestedTreeMutation }, root)
      if (save || requestedTreeMutation) {
        t.equal(q.pop(), root)
      }
      t.equal(q.pop(), child)
      t.equal(q.length, 0)
    }
  }
  t.end()
})

t.test('a deeply nested tree is traversed without JS recursion', t => {
  let node = { edgesOut: new Map([['missing', { type: 'dev' }]]) }
  const leaf = node
  for (let i = 0; i < 20000; i++) {
    node = { edgesOut: new Map([['child', { type: 'prod', valid: true, to: node }]]) }
  }
  const depsQueue = new DepsQueue()
  seed({ options: {} }, { depsQueue }, node)
  t.equal(depsQueue.length, 1)
  t.equal(depsQueue.pop(), leaf)
  t.end()
})
