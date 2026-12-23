'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.reifyBuild', null)
const selected = diff => choose(rules.write, {
  add: () => diff.action === rules.actions[0], change: () => diff.action === rules.actions[1],
})

// Unlike unpack, this visit runs on the way out. Filter all siblings
// before descending, keep their order and handle shared or cyclic diffs.
const order = root => {
  const nodes = []
  const seen = new Set()
  const stack = [{ diff: root }]
  while (stack.length) {
    const { diff, leave } = stack.pop()
    if (leave) {
      if (!diff.ideal.isProjectRoot) {
        nodes.push(diff.ideal)
      }
    } else if (!seen.has(diff)) {
      seen.add(diff)
      stack.push({ diff, leave: true })
      const children = (diff.children || []).filter(selected)
      for (let i = children.length - 1; i >= 0; --i) {
        stack.push({ diff: children[i] })
      }
    }
  }
  return nodes
}

module.exports = arb => {
  process.emit('time', 'start', rules.timer)
  const nodes = order(arb.diff)
  for (const node of arb.diff.unchanged) {
    const tree = node.root.target
    if (choose(rules.managed, {
      direct: () => node.parent === tree, active: () => !node.inert,
      top: () => node.target.fsTop === tree, link: () => node.isLink,
    })) {
      nodes.push(node)
    }
  }
  return arb.rebuild({ nodes, handleOptionalFailure: rules.optional })
    .then(() => process.emit('time', 'end', rules.timer))
}
