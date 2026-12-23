'use strict'

const assert = require('node:assert/strict')
const { call } = require('../../workspaces/arb-client.cjs')
const { run } = require('./arb-live.cjs')
const api = require('../../workspaces/arb-place-prune.cjs')

class Prune {
  pruneDedupable (n, descend = true) { return api.deduplicate(this, n, descend) }
  pruneForReplacement (n, old) { return api.invalidated(n, old) }
  replaceOldDep () { return api.replace(this) }
}

const graph = (C, events) => {
  const nodes = []
  const node = name => {
    const initial = nodes[0] || {}
    let root = initial
    const n = {
      location: name, name, children: new Map(), fsChildren: new Set(),
      edgesOut: new Map(), edgesIn: new Set(),
      set root (value) { events.push(['root', name, value === null]); root = value },
      get root () { return root },
      canDedupe (...args) { events.push(['dedupe', name, ...args]); return this.eligible },
      * ancestry () { events.push(['ancestors', name]); yield this },
    }
    nodes.push(n)
    return n
  }
  const edge = (from, to, valid = true, peer = false) => {
    const e = {
      from, to, peer,
      get valid () { events.push(['valid', from.name, to.name]); return valid },
    }
    from.edgesOut.set(to.name, e)
    to.edgesIn.add(e)
    return e
  }
  const trial = Object.assign(Object.create(C.prototype), {
    needEvaluation: new Set(),
    warnPeerConflict (e, dep) { events.push(['warn', e.from.name, e.to.name, dep === this.dep]) },
  })
  const state = () => [nodes.map(n => [n.name, n.root === null]), [...trial.needEvaluation].map(n => n.name)]
  return { node, edge, trial, state }
}

const dedupe = (mask, descend) => (C, events) => {
  const { node, edge, trial, state } = graph(C, events)
  const [a, b, c, d, e, f, g, h, outside] = ['root', 'Z', 'á', '🐱', 'A', 'δ', 'g', 'h', 'outside'].map(node)
  for (const n of [b, c]) {
    a.children.set(n.name, n)
  }
  c.children.set('g', g)
  a.fsChildren.add(d)
  a.fsChildren.add(e)
  d.children.set('f', f)
  e.children.set('h', h)
  const selected = [a, b, c, f, g, h]
  selected.forEach((n, i) => { n.eligible = mask & (1 << i) })
  edge(a, b)
  edge(b, c)
  edge(c, b)
  edge(c, g)
  edge(f, g)
  edge(h, f)
  edge(outside, c, !!(mask & 64))
  trial.preferDedupe = !!(mask & 128)
  trial.explicitRequest = !!(mask & 256)
  trial.pruneDedupable(a, descend)
  return state()
}

const invalid = mask => (C, events) => {
  const { node, edge, trial, state } = graph(C, events)
  const [n, a, b, c, other] = ['new', 'a', 'b', 'c', 'other'].map(node)
  const edges = [[n, a], [n, b], [a, n], [a, b], [b, c], [c, a], [other, a], [other, c]]
  edges.forEach(([src, dest], i) => edge(src, dest, !!(mask & (1 << i))))
  n.edgesOut.set('missing', { to: null, get valid () { throw new Error('missing endpoint') } })
  const old = [b, c].filter((_, i) => mask & (256 << i))
  trial.pruneForReplacement(n, old)
  return state()
}

const replace = mask => (C, events) => {
  const { node, edge, trial, state } = graph(C, events)
  const [target, old, next, src, host, a, b, other] =
    ['target', 'old', 'new', 'peer', 'host', 'a', 'b', 'other'].map(node)
  old.parent = target
  src.parent = mask & 1 ? null : target
  host.isProjectRoot = !!(mask & 2)
  host.isWorkspace = !!(mask & 4)
  const e = edge(src, old, true, !(mask & 8))
  e.peerConflicted = !!(mask & 16)
  edge(host, src, !(mask & 32))
  edge(old, a)
  edge(a, b)
  edge(b, a)
  if (mask & 64) {
    edge(other, b)
  }
  if (mask & 128) {
    edge(next, a, !!(mask & 256))
  }
  next.satisfies = req => {
    events.push(['accept', req === e])
    return !!(mask & 512)
  }
  const clean = edge(src, b, true, false)
  clean.peerConflicted = !!(mask & 1024)
  next.replace = dep => {
    events.push(['replace', dep === old])
    edge(other, src)
    for (const edge of dep.edgesOut.values()) {
      edge.to.edgesIn.delete(edge)
    }
    dep.edgesOut.clear()
    dep.edgesIn.clear()
    src.edgesOut.delete('old')
  }
  trial.oldDep = old
  trial.placed = next
  trial.dep = {}
  const prune = trial.pruneForReplacement
  trial.pruneForReplacement = (n, old) => {
    events.push(['prune', n === next, old.map(n => n.name)])
    return prune.call(trial, n, old)
  }
  trial.replaceOldDep()
  return state()
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 512; mask++) {
    for (const descend of [true, false, undefined]) {
      await compare(dedupe(mask, descend))
    }
  }
  for (let mask = 0; mask < 1024; mask++) {
    await compare(invalid(mask))
  }
  for (let mask = 0; mask < 2048; mask++) {
    await compare(replace(mask))
  }
  for (const input of [[], {}, false, 1, 'prune']) {
    const { state } = await protect(() => call('arb.placePrune', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-place-prune', 'place-dep', Prune, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
