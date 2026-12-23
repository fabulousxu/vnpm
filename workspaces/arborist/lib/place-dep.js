'use strict'

const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const conflict = require('../../arb-place-conflict.cjs')
const prune = require('../../arb-place-prune.cjs')
const deepest = require('./deepest-nesting-target.js')
const CanPlaceDep = require('./can-place-dep.js')
const { KEEP, CONFLICT } = CanPlaceDep
const Link = require('./link.js')
const rules = call('arb.place', null)

const search = trial => {
  for (const target of trial.getStartNode().ancestry()) {
    const edge = target.edgesOut.get(trial.edge.name)
    if (choose(rules.skip, {
      nested: () => !target.isTop, declared: () => edge, peer: () => edge.peer,
    })) {
      continue
    }
    const attempt = new CanPlaceDep({
      dep: trial.dep, edge: trial.edge, parent: trial.parent && trial.parent.canPlace, target,
      preferDedupe: trial.preferDedupe, explicitRequest: trial.explicitRequest, auditReport: trial.auditReport,
    })
    trial.checks.set(target, attempt)
    if (attempt.canPlaceSelf !== CONFLICT) {
      trial.canPlaceSelf = attempt
    }
    const blocked = attempt.canPlace === CONFLICT
    if (!blocked) {
      trial.canPlace = attempt
    }
    let parent
    if (choose(rules.stop, {
      conflict: () => blocked, error: () => trial.dep.errors.length,
      nested: () => trial.installStrategy === 'nested', shallow: () => trial.installStrategy === 'shallow',
      parent: () => (parent = target.resolveParent), project: () => parent.isProjectRoot,
    })) {
      break
    }
  }
}

const copy = trial => new trial.dep.constructor({
  name: trial.dep.name,
  pkg: trial.dep.package,
  resolved: trial.dep.resolved,
  integrity: trial.dep.integrity,
  installLinks: trial.installLinks,
  legacyPeerDeps: trial.legacyPeerDeps,
  error: trial.dep.errors[0],
  ...(trial.dep.packageExtensionsApplied && { packageExtensionsApplied: trial.dep.packageExtensionsApplied }),
  ...(trial.dep.npmExtensionApplied && { npmExtensionApplied: trial.dep.npmExtensionApplied }),
  ...(trial.dep.overrides && { overrides: trial.dep.overrides }),
  ...(trial.dep.isLink && { target: trial.dep.target, realpath: trial.dep.realpath }),
})

const clean = (trial, target) => {
  const edge = trial.edge
  if (choose(rules.warn, { peer: () => edge.peer, invalid: () => !trial.placed.satisfies(edge) })) {
    trial.warnPeerConflict()
  }
  if (choose(rules.shadowed, {
    valid: () => edge.valid, resolved: () => edge.to, other: () => edge.to !== trial.placed,
  })) {
    trial.pruneDedupable(edge.to, false)
  }
  for (const node of target.root.inventory.query('name', trial.name)) {
    if (choose(rules.below, { descendant: () => node.isDescendantOf(target), nested: () => !node.isTop })) {
      trial.pruneDedupable(node, false)
      if (node.root === target.root) {
        for (const child of node.children.values()) {
          trial.pruneDedupable(child, false)
        }
      }
    }
  }
}

const peers = (trial, virtualRoot) => {
  for (const edge of trial.placed.edgesOut.values()) {
    let dep
    if (choose(rules.pending, {
      invalid: () => !edge.valid, peer: () => edge.peer, clean: () => !edge.peerConflicted,
      available: () => (dep = virtualRoot.children.get(edge.name)), accepted: () => dep.satisfies(edge),
    })) {
      // The pinned constructor passes the singular property to children.
      trial.children.push(new PlaceDep({
        auditReport: trial.auditReport, explicitRequest: trial.explicitRequest,
        force: trial.force, installLinks: trial.installLinks, installStrategy: trial.installStrategy,
        legacyPeerDeps: trial.legacyPeerDeps, preferDedupe: trial.preferDedupe,
        strictPeerDeps: trial.strictPeerDeps, updateNames: trial.updateName, parent: trial,
        dep, node: trial.placed, edge,
      }))
    }
  }
}

class PlaceDep {
  constructor (options) {
    for (const key of rules.fields) {
      const value = options[key]
      this[key] = key === 'parent' ? value || null : value
    }
    this.canPlace = null
    this.canPlaceSelf = null
    this.checks = new Map()
    this.children = []
    this.needEvaluation = new Set()
    this.peerConflict = null
    this.placed = null
    this.target = null
    this.current = this.edge.to
    this.name = this.edge.name
    this.top = this.parent?.top || this
    if (choose(rules.current, {
      resolved: () => this.edge.to, valid: () => !this.edge.error, implicit: () => !this.explicitRequest,
      unchanged: () => !this.updateNames.includes(this.edge.name),
      accepted: () => !this.auditReport?.isVulnerable(this.edge.to),
    })) {
      return
    }

    search(this)
    const decision = conflict.select(this)
    if (decision === 'fail') {
      return this.failPeerConflict()
    }
    if (decision === 'warn') {
      this.warnPeerConflict()
      return
    }
    if (decision === 'self') {
      this.canPlace = this.canPlaceSelf
    }
    const { target } = this.canPlace
    process.emit('log', 'silly', 'placeDep', target.location || 'ROOT', `${this.dep.name}@${this.dep.version}`,
      this.canPlace.description, `for: ${this.edge.from.package._id || this.edge.from.location}`,
      call('arb.place', String(this.edge.spec || '*')))

    if (choose(rules.keep, {
      conflict: () => this.canPlace.canPlace === CONFLICT,
      self: () => this.canPlace.canPlaceSelf === KEEP, full: () => this.canPlace.canPlace === KEEP,
    })) {
      if (choose(rules.warn, { peer: () => this.edge.peer, invalid: () => !this.edge.valid })) {
        this.warnPeerConflict()
      }
      this.pruneDedupable(target)
      return
    }

    for (let node = target; node; node = node.resolveParent) {
      if (choose(rules.cycle, { same: () => node.matches(this.dep), nested: () => !node.isTop })) {
        this.placed = new Link({ parent: target, target: node })
        return
      }
    }
    const virtualRoot = this.dep.parent
    this.placed = copy(this)
    this.oldDep = target.children.get(this.name)
    if (this.oldDep) {
      this.replaceOldDep()
    } else {
      this.placed.parent = target
    }
    clean(this, target)
    peers(this, virtualRoot)
  }

  replaceOldDep () { return prune.replace(this) }
  pruneForReplacement (node, oldDeps) { return prune.invalidated(node, oldDeps) }
  pruneDedupable (node, descend = true) { return prune.deduplicate(this, node, descend) }
  get isMine () { return conflict.isMine(this) }
  warnPeerConflict (edge, dep) { return conflict.warn(this, edge, dep) }
  failPeerConflict (edge, dep) { return conflict.fail(this, edge, dep) }
  explainPeerConflict (edge, dep) { return conflict.explain(this, edge, dep) }

  getStartNode () {
    return deepest(this.parent?.getStartNode() || this.edge.from, this.name)
  }

  get allChildren () {
    const pending = new Set(this.children)
    for (const trial of pending) {
      for (const child of trial.children) {
        pending.add(child)
      }
    }
    return [...pending]
  }
}

module.exports = PlaceDep
