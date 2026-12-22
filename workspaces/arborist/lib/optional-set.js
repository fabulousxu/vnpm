'use strict'

const { call } = require('../../arb-client.cjs')
const { reach, gather } = require('../../arb-walk.cjs')
const { ascend, incoming } = call('arb.optional', null)

module.exports = failed => {
  const { nodes, order } = reach([failed], (node, add) => {
    for (const edge of node.edgesIn) {
      if (ascend[+!!edge.optional]) {
        add(edge.from)
      }
    }
  })
  const seeds = new Set(order.map(id => nodes[id]))
  return gather(seeds, edge => {
    const rule = incoming[+seeds.has(edge.to)]
    return rule && rule[+!!edge.from?.inert]
  })
}
