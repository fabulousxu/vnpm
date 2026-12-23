'use strict'

const t = require('tap')
const { join } = require('node:path')
const { Node, Link } = require('../vnpm-adapter/workspaces/arborist/lib/index.js')
const { virtualRoot, resolver, collect } = require('../vnpm-adapter/workspaces/arb-ideal-edge.cjs')

const setup = (pkg, global = false) => {
  const path = process.cwd()
  const owner = new Node({ path, pkg: { name: 'project', ...pkg } })
  const arb = { options: { global }, idealTree: { realpath: path, meta: { checkYarnLock: s => s } },
    [Symbol.for('updateNames')]: [] }
  const calls = []
  const state = {
    peerSetSource: new WeakMap(), virtualRoots: new Map(), requests: new Set(),
    manifests: new Map(), loadFailures: new Set(), linkNodes: new Set(),
    async manifest (spec) {
      calls.push(spec.raw)
      return { name: spec.name, version: spec.rawSpec === '^1' ? '1.0.0' : '2.0.0' }
    },
  }
  return { arb, state, owner, calls }
}

t.test('virtual roots by source identity and child link targets', t => {
  const { owner, arb, state } = setup({ dependencies: { x: '*', y: 'file:./local' } })
  const x = new Node({ parent: owner, pkg: { name: 'x', version: '1.0.0' } })
  const y = new Link({ parent: owner, name: 'y', realpath: join(owner.path, 'local'), pkg: { name: 'y' } })
  const root = virtualRoot(arb, state, owner, true)
  t.equal(root.sourceReference, owner)
  t.equal(root.package, owner.package)
  t.equal(root.children.has(x.name), false)
  t.equal(root.inventory.get('local').sourceReference, y.target)
  t.equal(virtualRoot(arb, state, owner, true), root)
  const next = virtualRoot(arb, state, owner)
  t.not(next, root)
  t.equal(virtualRoot(arb, state, owner, true), next)
  t.end()
})

t.test('primary constraint, advisory ranges, and required sets', async t => {
  for (const range of ['*', '^1', '^2']) {
    for (const kind of ['peer', 'peerOptional']) {
      for (const primary of [false, true]) {
        const { owner, arb, state, calls } = setup({ dependencies: { x: range } })
        const root = virtualRoot(arb, state, owner)
        const other = new Node({ parent: root, pkg: {
          name: 'other', peerDependencies: { x: '^1' },
          peerDependenciesMeta: { x: { optional: kind === 'peerOptional' } },
        } })
        const required = new Set([other])
        if (primary) {
          required.add(root)
        }
        const seen = []
        const fromEdge = resolver(arb, state, async (a, s, fn, node, must) => {
          t.equal(a, arb)
          t.equal(s, state)
          t.equal(fn, fromEdge)
          t.equal(must, required)
          seen.push(node)
          return node
        })
        const dep = await fromEdge(root.edgesOut.get('x'), root, other.edgesOut.get('x'), required)
        t.equal(dep.version, range === '^2' ? '2.0.0' : '1.0.0')
        t.equal(root.children.get('x'), dep)
        t.equal(seen[0], dep)
        t.equal(seen.length, 1)
        t.equal(state.peerSetSource.get(dep), owner)
        t.equal(required.has(dep), primary || kind === 'peer')
        t.strictSame(calls, range === '^1' ? ['x@^1'] : ['x@' + range, 'x@^1'])
      }
    }
  }
})

t.test('collect in source order, return sorted and reuse compatible peers', async t => {
  const { owner, arb, state, calls } = setup({ dependencies: { z: '*', a: '^1', b: '*' } }, true)
  owner.edgesOut.get('b').peerConflicted = true
  const fromEdge = resolver(arb, state, async () => { throw new Error('global should not recurse') })
  const tasks = await collect(arb, state, owner, fromEdge)
  t.strictSame(calls, ['z@*', 'a@^1'])
  t.strictSame(tasks.map(({ edge, dep }) => [edge.name, dep.version]), [['a', '1.0.0'], ['z', '2.0.0']])
  const peer = new Node({ path: join(owner.path, 'peer'), pkg: { name: 'peer', peerDependencies: { a: '*' } } })
  state.peerSetSource.set(peer, owner)
  const cached = await collect(arb, state, peer, fromEdge)
  t.equal(cached[0].dep, tasks[0].dep)
  t.equal(cached[0].edge, peer.edgesOut.get('a'))
  peer.package = { name: 'peer', peerDependencies: { a: '^2' } }
  const refreshed = await collect(arb, state, peer, fromEdge)
  t.not(refreshed[0].dep, tasks[0].dep)
  t.equal(refreshed[0].dep.parent.sourceReference, owner)
  t.strictSame(calls, ['z@*', 'a@^1', 'a@^2'])
})
