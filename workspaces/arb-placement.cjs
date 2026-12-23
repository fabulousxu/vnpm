'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const deepest = require('./arborist/lib/deepest-nesting-target.js')
const peerSets = require('./arborist/lib/peer-entry-sets.js')
const rules = call('arb.placement', null)
const symbols = Object.fromEntries(rules.labels.map(label => [label, Symbol(label)]))
const { OK, KEEP, REPLACE, CONFLICT } = symbols
const version = v => [typeof v, typeof v === 'string' ? v : '']

const compatible = (dep, entry) => {
  const pending = new Set([entry])
  for (const node of pending) {
    for (const edge of node.edgesOut.values()) {
      if (!choose(rules.relevant, { peer: () => edge.peer, valid: () => edge.valid })) {
        continue
      }
      const next = dep.parent.children.get(edge.name)
      const action = choose(rules.move, {
        replacement: () => next, satisfied: () => next.satisfies(edge), target: () => edge.to,
      })
      if (action === 'conflict') {
        return false
      }
      if (action === 'walk') {
        pending.add(edge.to)
      }
    }
  }
  return true
}

const movable = (trial, current, target, dep) => {
  let allowed = true
  for (const [entry, peers] of peerSets(current)) {
    if (choose(rules.ignored, { edge: () => entry === trial.edge, entry: () => entry === trial.peerEntryEdge })) {
      continue
    }
    const node = entry.to
    const changed = dep.parent.children.get(node.name)
    if (changed ? changed.canReplace(node, dep.parent.children.keys()) : compatible(dep, node)) {
      continue
    }
    for (const peer of peers) {
      const limit = deepest(entry.from, peer.name)
      if (choose(rules.blocked, { deepest: () => limit === target, below: () => target.isDescendantOf(limit) })) {
        allowed = false
        break
      }
    }
  }
  return allowed
}

const check = trial => {
  const { target, targetEdge, current, dep } = trial
  const action = choose(rules.initial, {
    error: () => dep.errors.length, current: () => current,
    declared: () => targetEdge, peer: () => targetEdge.peer, nested: () => !target.isTop,
    incompatible: () => !dep.satisfies(targetEdge), different: () => targetEdge !== trial.edge,
  })
  if (action === 'current') {
    return trial.checkCanPlaceCurrent()
  }
  if (action === 'empty') {
    return trial.checkCanPlaceNoCurrent()
  }
  return symbols[action]
}

const empty = trial => {
  const { target, peerEntryEdge, dep, name } = trial
  const earlier = target !== peerEntryEdge.from && target.resolve(name)
  if (earlier) {
    for (const edge of earlier.edgesIn.values()) {
      if (choose(rules.shadowed, {
        descendant: () => edge.from.isDescendantOf(target),
        valid: () => edge.valid, rejects: () => !dep.satisfies(edge),
      })) {
        return CONFLICT
      }
    }
  }
  return trial.canPlacePeers(OK)
}

const existing = trial => {
  const { preferDedupe, explicitRequest, current, target, edge, dep } = trial
  const match = choose(rules.duplicate, {
    matches: () => dep.matches(current), satisfied: () => current.satisfies(edge),
    override: () => trial.edgeOverride, explicit: () => explicitRequest,
  })
  if (match !== 'compare') {
    return symbols[match]
  }
  const old = current.version
  const next = dep.version
  const upgrade = choose(rules.upgrade, {
    versions: () => old && next,
    older: () => call('arb.placement', [...version(next), ...version(old)]),
    affected: () => trial.auditReport?.isVulnerable(current),
    fixed: () => !trial.auditReport.isVulnerable(dep),
  })
  let result
  const read = {
    upgrade: () => upgrade, lower: () => !upgrade, prefer: () => preferDedupe,
    implicit: () => !explicitRequest, satisfied: () => current.satisfies(edge),
    replaceable: () => dep.canReplace(current),
    peers: () => (result = trial.canPlacePeers(REPLACE)) !== CONFLICT,
  }
  if (choose(rules.first, read)) {
    return result
  }
  if (choose(rules.keep, read)) {
    return KEEP
  }
  if (choose(rules.retry, read)) {
    return result
  }
  const action = choose(rules.fallback, {
    deepest: () => target === trial.deepestNestingTarget,
    regular: () => !edge.peer, owner: () => target === edge.from, top: () => !trial.parent,
  })
  if (action === 'peers' || (action === 'move' && movable(trial, current, target, dep))) {
    return trial.canPlacePeers(REPLACE)
  }
  return CONFLICT
}

const descend = (edge, path) => choose(rules.descend, {
  peer: () => edge.peer, target: () => edge.to, fresh: () => !path.includes(edge.to),
})
const conclude = (state, conflict) => choose(rules.conclude, { conflict: () => conflict }) === 'original'
  ? state : CONFLICT

module.exports = { symbols, check, existing, empty, descend, conclude }
