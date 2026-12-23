'use strict'

const { call } = require('./arb-client.cjs')
const { log } = require('./log.cjs')
const choose = require('./arb-decision.cjs')
const { CONFLICT } = require('./arborist/lib/can-place-dep.js')
const entries = require('./arborist/lib/peer-entry-sets.js')
const rules = call('arb.placeConflict', null)

const read = edge => ({
  workspace: () => edge.from.isWorkspace,
  project: () => edge.from.isProjectRoot,
  peer: () => edge.peer,
})

const isMine = trial => {
  const { edge } = trial.top
  const node = edge.from
  const action = choose(rules.source, {
    workspace: () => node.isWorkspace, project: () => node.isProjectRoot, peer: () => edge.peer,
  })
  if (action !== 'scan') {
    return action === 'mine'
  }
  let indirect = false
  for (const request of node.edgesIn) {
    const next = choose(rules.incoming, read(request))
    if (next === 'mine') {
      return true
    }
    indirect ||= next === 'entries'
  }
  if (indirect) {
    for (const request of entries(node).keys()) {
      if (choose(rules.entry, read(request))) {
        return true
      }
    }
  }
  return false
}

const select = trial => choose(rules.select, {
  placed: () => trial.canPlace, force: () => trial.force, mine: () => trial.isMine,
  strict: () => trial.strictPeerDeps, self: () => trial.canPlaceSelf,
})

const warn = (trial, edge, dep) => {
  edge ||= trial.edge
  dep ||= trial.dep
  edge.peerConflicted = true
  const info = trial.explainPeerConflict(edge, dep)
  log.warn(rules.code, rules.warning, info)
}

const fail = (trial, edge, dep) => {
  edge ||= trial.top.edge
  dep ||= trial.top.dep
  const info = trial.explainPeerConflict(edge, dep)
  throw Object.assign(new Error(rules.failure), info)
}

const explain = (trial, edge, dep) => {
  const current = edge.from.resolve(edge.name)
  const info = {
    code: rules.code, edge: edge.explain(), dep: dep.explain(edge),
    force: trial.force, isMine: trial.isMine, strictPeerDeps: trial.strictPeerDeps,
  }
  if (trial.parent) {
    info.current = current && current.explain(edge)
    info.peerConflict = trial.current && trial.current.explain(trial.edge)
    return info
  }
  info.current = current && current.explain()
  if (choose(rules.witness, {
    self: () => trial.canPlaceSelf,
    accepted: () => trial.canPlaceSelf.canPlaceSelf !== CONFLICT,
  })) {
    for (const child of trial.canPlaceSelf.conflictChildren) {
      if (child.current) {
        info.peerConflict = { current: child.current.explain(), peer: child.dep.explain(child.edge) }
        break
      }
    }
  } else {
    info.peerConflict = {
      current: trial.current && trial.current.explain(),
      peer: trial.dep.explain(trial.edge),
    }
  }
  return info
}

module.exports = { isMine, select, warn, fail, explain }
