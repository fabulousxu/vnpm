'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.diffScope', null)
const outgoing = node =>
  node ? [...node.edgesOut.values()].filter(e => e.to).map(e => e.to) : []

const walk = (start, oldTree, newTree, selected, extra) => {
  const pending = [start]
  const seen = new Set()
  while (pending.length) {
    const original = pending.pop()
    if (seen.has(original)) {
      continue
    }
    seen.add(original)
    selected.add(original)
    const target = original.target
    const location = target.location
    const ideal = outgoing(newTree.inventory.get(location))
    const current = oldTree.inventory.get(location)
    const actual = outgoing(current)
    if (current) {
      for (const node of current.children.values()) {
        if (node.extraneous) {
          extra.add(node)
        }
      }
    }
    const sources = { ideal, actual, target: [target] }
    for (const key of original.isLink ? rules.pushLink : rules.push) {
      for (const item of sources[key]) {
        pending.push(item)
      }
    }
  }
}

const scope = (actual, ideal, filterNodes) => {
  const selected = new Set()
  const extra = new Set()
  for (const filterNode of filterNodes) {
    const { root } = filterNode
    if (!choose(rules.accepted, { ideal: () => root === ideal, actual: () => root === actual })) {
      throw new Error(rules.invalid)
    }
    const target = root.target
    const [first] = [...target.edgesOut.values()].filter(e => choose(rules.edge, {
      destination: () => e.to, direct: () => e.to === filterNode, indirect: () => e.to.target === filterNode,
    }))
    const seed = {
      root: () => root, target: () => target, ideal: () => ideal, actual: () => actual,
      dependency: () => first.to, dependencyTarget: () => first.to.target, selected: () => filterNode,
    }
    for (const key of first && first.to ? rules.seedEdge : rules.seed) {
      selected.add(seed[key]())
    }
    walk(filterNode, actual, ideal, selected, extra)
  }
  for (const node of extra) {
    selected.add(node)
  }
  return selected
}

const accepts = (selected, actual, ideal) => choose(rules.include, {
  unfiltered: () => !selected.size, ideal: () => selected.has(ideal), actual: () => selected.has(actual),
})

module.exports = { scope, accepts }
