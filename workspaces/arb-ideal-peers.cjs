'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.idealPeers', null)
const compare = new Intl.Collator('en').compare

const conflict = (arb, state, edge, other) => {
  const current = edge.from.resolve(edge.name).explain()
  const explanation = {
    code: rules.code, current, currentEdge: other ? other.explain() : null,
    edge: edge.explain(), strictPeerDeps: state.strictPeerDeps, force: arb.options.force,
  }
  throw Object.assign(new Error(rules.message), explanation)
}

const status = edge => ({
  peer: () => edge.peer, valid: () => edge.valid, present: () => edge.to,
})

module.exports = async (arb, state, fromEdge, node, required) => {
  const pending = [...node.edgesOut.values()]
    .filter(edge => choose(rules.pending, status(edge)))
    .sort((left, right) => compare(left.name, right.name))
  for (const edge of pending) {
    if (!node.parent) {
      break
    }
    if (choose(rules.ready, status(edge))) {
      continue
    }
    const other = node.parent.edgesOut.get(edge.name)
    const { isProjectRoot, isWorkspace } = node.parent.sourceReference
    const allow = choose(rules.allow, {
      force: () => arb.options.force, external: () => !(isProjectRoot || isWorkspace),
      lenient: () => !state.strictPeerDeps,
    })
    if (!edge.to) {
      if (!other) {
        if (edge.type === 'peerOptional') {
          const current = node.parent.sourceReference.resolve(edge.name)
          if (choose(rules.omit, { missing: () => !current, satisfies: () => current.satisfies(edge) })) {
            continue
          }
        }
        await fromEdge(edge, node.parent, null, required)
        continue
      }
      const dep = await fromEdge(other, node.parent, edge, required)
      const action = choose(rules.after, {
        valid: () => edge.valid, allow: () => allow,
        optional: () => !required.has(dep), failed: () => state.loadFailures.has(dep),
        attached: () => node.parent,
      })
      if (action === 'stop') {
        break
      }
      if (action === 'fail') {
        conflict(arb, state, edge, other)
      }
      if (action === 'mark') {
        edge.peerConflicted = true
      }
      continue
    }

    // Resolve separately first. A successful canReplace permits another
    // traversal using the live parent, which recursion may have changed.
    const current = edge.to
    const trial = await fromEdge(edge, null, null, required)
    if (trial.canReplace(current)) {
      await fromEdge(edge, node.parent, null, required)
      continue
    }
    if (!choose(rules.tolerate, {
      allow: () => allow, optional: () => !required.has(edge.from),
      failed: () => state.loadFailures.has(current),
    })) {
      conflict(arb, state, edge, other)
    }
  }
  return node
}
