'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.idealProblems', null)
const names = Symbol.for('updateNames')

const problems = (arb, state, node) => {
  const owner = choose(rules.local, {
    project: () => node.isProjectRoot, workspace: () => node.isWorkspace,
  })
  const bundled = new Set(owner ? [] : node.package.bundleDependencies || [])
  const edges = []
  for (const edge of node.edgesOut.values()) {
    if (choose(rules.issue, {
      bundled: () => bundled.has(edge.name), present: () => edge.to,
      failed: () => state.loadFailures.has(edge.to), missing: () => !edge.to,
      invalid: () => !edge.valid, regular: () => edge.type !== 'peerOptional',
      explicit: () => state.requests.has(edge), saving: () => arb.options.save !== false,
      requested: () => state.requestedTreeMutation, workspace: () => edge.to.isWorkspace,
      named: () => arb[names].includes(edge.name), report: () => arb.auditReport,
      vulnerable: () => arb.auditReport.isVulnerable(edge.to),
    })) {
      edges.push(edge)
    }
  }
  return edges
}

// Keep the child order within each level. A lower node can only be
// returned once all viable nodes in shallower levels have been checked.
const nearest = (root, edge) => {
  const queue = [...root.children.values()]
  for (const node of queue) {
    if (choose(rules.eligible, {
      name: () => node.name === edge.name, outside: () => !node.inDepBundle,
      satisfies: () => node.satisfies(edge),
    })) {
      return node
    }
    for (const child of node.children.values()) {
      queue.push(child)
    }
  }
  return null
}

const shortcut = (arb, state, edge, dep) => {
  const retry = choose(rules.retry, {
    named: () => arb[names].includes(edge.name), explicit: () => state.requests.has(edge),
    present: () => edge.to, vulnerable: () => arb.auditReport?.isVulnerable(edge.to),
  })
  if (choose(rules.search, {
    unresolved: () => !dep, peerOptional: () => edge.type === 'peerOptional', implicit: () => !retry,
  })) {
    return nearest(edge.from.resolveParent || edge.from, edge)
  }
  return dep
}

module.exports = { problems, shortcut }
