'use strict'

const t = require('tap')
const api = require('../vnpm-adapter/workspaces/arb-place-prune.cjs')

const node = (location, removable) => ({
  location, edgesOut: new Map(), edgesIn: new Set(), children: new Map(), fsChildren: new Set(),
  canDedupe: () => removable, root: true, * ancestry () { yield this },
})
const connect = (from, to, peer = false, valid = true) => {
  const edge = { from, to, peer, valid }
  from.edgesOut.set(to.location, edge)
  to.edgesIn.add(edge)
  return edge
}

t.test('deduplication visits physical then filesystem children in location order', t => {
  const top = node('top')
  const extra = node('extra')
  const plain = node('a')
  const duplicate = node('b', true)
  const child = node('a/c', true)
  top.children.set('b', duplicate)
  top.children.set('a', plain)
  extra.children.set('a/c', child)
  top.fsChildren.add(extra)
  const seen = []
  const trial = {
    pruneDedupable (item) {
      seen.push(item.location)
      api.deduplicate(this, item, true)
    },
  }
  api.deduplicate(trial, top, false)
  t.strictSame(seen, [])
  api.deduplicate(trial, top, true)
  t.strictSame(seen, ['a', 'b', 'a/c'])
  t.equal(plain.root, true)
  t.equal(duplicate.root, null)
  t.equal(child.root, null)
  t.end()
})

t.test('replacement rescans after updating the peer and preserves external consumers', t => {
  for (const owned of [true, false]) {
    const source = node('source')
    source.isProjectRoot = owned
    const owner = node('owner')
    const oldDep = node('old')
    const target = node('target')
    const gone = node('gone')
    const invalid = node('invalid')
    const retained = node('retained')
    const placed = node('placed')
    oldDep.parent = owner.parent = target
    const events = []
    const edge = connect(owner, oldDep, true)
    connect(source, owner)
    const retired = connect(oldDep, gone)
    connect(oldDep, retained)
    connect(placed, retained)
    const shared = connect(source, oldDep)
    connect(gone, retained)
    connect(source, retained)
    connect(placed, invalid, false, false)
    connect(invalid, retained)
    placed.satisfies = () => false
    placed.replace = old => {
      t.equal(old, oldDep)
      events.push('replace')
      for (const out of old.edgesOut.values()) {
        out.to.edgesIn.delete(out)
      }
      t.equal(gone.edgesIn.has(retired), false)
      for (const request of old.edgesIn) {
        request.from.edgesOut.delete(old.location)
      }
      t.equal(source.edgesOut.get(old.location) === shared, false)
      old.edgesOut.clear()
      old.edgesIn.clear()
      owner.edgesOut.clear()
    }
    const trial = {
      oldDep, placed, needEvaluation: new Set(),
      warnPeerConflict (request) { t.equal(request, edge); events.push('warn') },
      pruneForReplacement (item, deps) {
        events.push('prune')
        t.equal(item, placed)
        t.strictSame(deps.map(d => d.location), ['gone'])
        api.invalidated(item, deps)
      },
    }
    api.replace(trial)
    t.strictSame(events, owned ? ['warn', 'replace', 'prune'] : ['replace', 'prune'])
    t.equal(gone.root, null)
    t.equal(retained.root, true)
    t.equal(invalid.root, null)
    t.equal(owner.root, owned ? true : null)
    t.equal(trial.needEvaluation.has(source), !owned)
  }
  t.end()
})
