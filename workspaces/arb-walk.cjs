'use strict'

const { call } = require('./arb-client.cjs')
const decide = (...args) => call('arb.gather', args)

// Assign identities without serializing mutable nodes. The next wave is
// selected by Lean after visiting all of the previous wave in order.
// In particular a getter or a filter may mutate a later adjacency list.
const reach = (roots, read) => {
  const ids = new Map()
  const nodes = [null]
  const order = []
  let candidates = []
  const offer = node => {
    if (!ids.has(node)) {
      ids.set(node, nodes.length)
      nodes.push(node)
    }
    candidates.push(ids.get(node))
  }
  for (const node of roots) {
    offer(node)
  }
  while (candidates.length) {
    const next = decide('wave', order.length, candidates)
    candidates = []
    for (const id of next) {
      order.push(id)
      read(nodes[id], offer)
    }
  }
  return { order, ids, nodes }
}

const gather = (set, edgeFilter) => {
  const { order, ids, nodes } = reach(new Set(set), (node, add) => {
    for (const edge of node.edgesOut.values()) {
      if (edge.to && edgeFilter(edge)) {
        add(edge.to)
      }
    }
  })
  return prune({ order, ids, nodes }, edgeFilter)
}

// Bundle loading marks shadowed entries during discovery. It must clear
// the flag at the exact point an outside user is observed.
const prune = ({ order, ids, nodes }, edgeFilter, retained) => {
  let scan = order
  for (;;) {
    // Mirror removals immediately so later getters/filters see exactly
    // the right membership. No user callback is replayed in Lean.
    const live = new Set(scan)
    const witnesses = []
    for (const id of scan) {
      const dep = nodes[id]
      for (const edge of dep.edgesIn) {
        const from = ids.get(edge.from) ?? 0
        if (!live.has(from) && edgeFilter(edge)) {
          retained?.(dep)
          witnesses.push([id, from])
          live.delete(id)
          break
        }
      }
    }
    const [again, next] = decide('prune', scan, witnesses)
    if (!again) {
      return new Set(next.map(i => nodes[i]))
    }
    scan = next
  }
}

module.exports = { gather, reach, prune }
