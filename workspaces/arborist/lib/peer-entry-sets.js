'use strict'

const { call } = require('../../arb-client.cjs')
const { reach } = require('../../arb-walk.cjs')
const [invalid, ordinary, peerEdge] = call('arb.peerSets', null)

const route = edge => !edge.valid ? invalid : edge.peer ? peerEdge : ordinary

const outgoing = (node, add) => {
  for (const edge of node.edgesOut.values()) {
    if (route(edge).follow && edge.to) {
      add(edge.to)
    }
  }
}

const connected = (node, add) => {
  outgoing(node, add)
  for (const edge of node.edgesIn) {
    if (route(edge).follow) {
      add(edge.from)
    }
  }
}

module.exports = node => {
  const union = reach([node], connected)
  const entries = new Map()
  for (const id of union.order) {
    const peer = union.nodes[id]
    for (const edge of peer.edgesIn) {
      const { entry } = route(edge)
      if (entry === 'include' || (entry === 'top' && edge.from.isTop)) {
        // Each entry may expose different getters. Keep the repeated
        // traversal and return distinct, ordered sets of the original nodes.
        const group = reach([peer], outgoing)
        if (call('arb.peerSets', [group.ids.get(node) ?? 0, group.order])) {
          entries.set(edge, new Set(group.order.map(i => group.nodes[i])))
        }
      }
    }
  }
  return entries
}
