'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const deepest = require('./arborist/lib/deepest-nesting-target.js')
const entries = require('./arborist/lib/peer-entry-sets.js')
const gather = require('./arborist/lib/gather-dep-set.js')
const rules = call('arb.placePrune', null)
const compare = new Intl.Collator('en').compare
const ordered = nodes => [...nodes].sort((a, b) => compare(a.location, b.location))

const exclusive = node => gather([node], edge => choose(rules.exclusive, {
  different: () => edge.to !== node, valid: () => edge.valid,
}))

const detach = group => {
  for (const dep of group) {
    dep.root = null
  }
}

const deduplicate = (trial, node, descend) => {
  const action = choose(rules.action, {
    removable: () => node.canDedupe(trial.preferDedupe, trial.explicitRequest),
    descend: () => descend,
  })
  if (action === 'drop') {
    detach(exclusive(node))
  } else if (action === 'visit') {
    const visit = parent => {
      for (const child of ordered(parent.children.values())) {
        trial.pruneDedupable(child)
      }
    }
    visit(node)
    for (const top of ordered(node.fsChildren)) {
      visit(top)
    }
  }
}

const invalidated = (node, oldDeps) => {
  const broken = [...node.edgesOut.values()].filter(edge => choose(rules.invalidEdge, {
    resolved: () => edge.to, invalid: () => !edge.valid,
  }))
  const roots = new Set(broken.map(edge => edge.to))
  for (const old of oldDeps) {
    for (const dep of exclusive(old)) {
      roots.add(dep)
    }
  }
  detach(gather(roots, edge => choose(rules.prune, {
    outside: () => edge.from !== node, different: () => edge.to !== node, valid: () => edge.valid,
  })))
}

// Collect both removal lists before replacing. Recompute referrers only
// after the replacement and invalidation have changed the live edges.
const replace = trial => {
  const target = trial.oldDep.parent
  const retired = []
  for (const [name, edge] of trial.oldDep.edgesOut.entries()) {
    if (choose(rules.retired, {
      absent: () => !trial.placed.edgesOut.has(name), resolved: () => edge.to,
    })) {
      retired.push(...gather([edge.to], other => other.to !== edge.to))
    }
  }
  const removed = []
  for (const edge of trial.oldDep.edgesIn) {
    if (!choose(rules.affected, {
      rejected: () => !trial.placed.satisfies(edge), peer: () => edge.peer,
      local: () => edge.from.parent === target, clean: () => !edge.peerConflicted,
    })) {
      continue
    }
    for (const entry of entries(edge.from).keys()) {
      const owner = entry.to
      const limit = deepest(owner)
      if (choose(rules.movable, {
        lower: () => limit !== target, external: () => !entry.from.isProjectRoot,
        ordinary: () => !entry.from.isWorkspace,
      })) {
        removed.push(...gather([owner], other => choose(rules.released, {
          different: () => other.to !== owner, clean: () => !other.peerConflicted,
        })))
      } else {
        trial.warnPeerConflict(edge, trial.dep)
      }
    }
  }
  trial.placed.replace(trial.oldDep)
  trial.pruneForReplacement(trial.placed, retired)
  for (const dep of removed) {
    for (const edge of dep.edgesIn) {
      trial.needEvaluation.add(edge.from)
    }
    dep.root = null
  }
}

module.exports = { deduplicate, invalidated, replace }
