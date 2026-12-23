'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { settle } = require('./arb-rebuild-set.cjs')
const rules = call('arb.reifyUnpack', null)
const reify = Symbol.for('reifyNode')

// Reify only uses synchronous, descent-only visits. Push siblings in
// insertion order so the last sibling is visited first, as in treeverse.
// Read children after visiting, and deduplicate diff objects, not nodes.
const walk = (diff, visit) => {
  const seen = new Set()
  const stack = [diff]
  while (stack.length) {
    const current = stack.pop()
    if (seen.has(current)) {
      continue
    }
    seen.add(current)
    visit(current)
    const children = current.children
    if (children) {
      children.forEach(item => stack.push(item))
    }
  }
}

const selected = (diff, state) => {
  if (!choose(rules.write, {
    change: () => diff.action === rules.actions[0], add: () => diff.action === rules.actions[1],
  })) {
    return
  }
  const node = diff.ideal
  const opened = state.bundleUnpacked.has(node)
  const missing = state.bundleMissing.has(node)
  if (choose(rules.needed, {
    present: () => node, child: () => !node.isRoot, fresh: () => !opened,
    missing: () => missing, ordinary: () => !node.inDepBundle,
  })) {
    return node
  }
}

const unpack = (arb, state) => {
  process.emit('time', 'start', rules.timer)
  const jobs = []
  walk(arb.diff, diff => {
    const node = selected(diff, state)
    if (node) {
      jobs.push(arb[reify](node))
    }
  })
  return settle(jobs).then(() => process.emit('time', 'end', rules.timer))
}

module.exports = { walk, selected, unpack }
