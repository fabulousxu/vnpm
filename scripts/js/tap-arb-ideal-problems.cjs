'use strict'

const t = require('tap')
const { problems, shortcut } = require('../vnpm-adapter/workspaces/arb-ideal-problems.cjs')
const names = Symbol.for('updateNames')
const arb = {
  options: { save: false }, [names]: ['named'],
  auditReport: { isVulnerable: to => to.old },
}
const state = { requests: new Set(), loadFailures: new Set(), requestedTreeMutation: false }

t.test('problem edges retain identity, original order and lazy checks', t => {
  const failed = {}
  const edge = (name, to, valid, type) => ({ name, to, valid, type })
  const peer = 'peerOptional'
  const edges = [
    edge('missing'), edge('skip', null, false, peer), edge('wanted', null, false, peer),
    edge('bad', {}, false, peer), edge('broken', {}), edge('named', { isWorkspace: true }, true),
    edge('named', {}, true), edge('other', { old: true }, true), edge('ok', {}, true),
    edge('failed', failed), { name: 'bundle', get to () { throw new Error('early') } },
  ]
  const tree = { package: { bundleDependencies: ['bundle'] }, edgesOut: edges }
  state.requests.add(edges[2])
  state.loadFailures.add(failed)
  const check = (xs, ids) => {
    t.equal(xs.length, ids.length)
    for (const [i, id] of ids.entries()) {
      t.equal(xs[i], edges[id])
    }
  }
  check(problems(arb, state, tree), [0, 2, 4, 6, 7])
  state.requestedTreeMutation = true
  check(problems(arb, state, tree), [0, 2, 3, 4, 6, 7])
  tree.isWorkspace = true
  t.throws(() => problems(arb, state, tree), { message: 'early' })
  edges.pop()
  tree.package = {}
  tree.isWorkspace = false
  check(problems({ ...arb, auditReport: null }, state, tree), [0, 2, 3, 4, 6])
  t.end()
})

t.test('peerOptional uses the nearest eligible occurrence unless explicitly refreshed', t => {
  const node = (name, children = [], inDepBundle = false) =>
    ({ name, children, inDepBundle, satisfies: other => other === edge })
  const deep = node('p')
  const shallow = node('p')
  const from = node('owner', [node('q', [deep]), node('p', [], true), shallow])
  const edge = { from, name: 'p', type: 'peerOptional', to: {} }
  const choose = dep => shortcut(arb, state, edge, dep)
  t.equal(choose(null), shallow)
  t.equal(choose(deep), deep)
  from.children.pop()
  t.equal(choose(null), deep)
  from.resolveParent = node('parent')
  t.equal(choose(null), null)
  from.resolveParent.children.push(shallow)
  t.equal(choose(null), shallow)
  edge.to.old = true
  t.equal(choose(null), null)
  t.equal(shortcut({ [names]: [] }, state, edge, null), shallow)
  state.requests.add(edge)
  t.equal(shortcut({ [names]: [] }, state, edge, null), null)
  t.end()
})
