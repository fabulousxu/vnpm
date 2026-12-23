'use strict'

const debug = require('./debug.js')
const deepest = require('./deepest-nesting-target.js')
const { symbols, check, existing, empty, descend, conclude } = require('../../arb-placement.cjs')

const compare = new Intl.Collator('en').compare
const snapshot = target => JSON.stringify(Array.from(target.root.inventory.entries(),
  ([key, { packageName, version, resolved }]) => [key, packageName, version, resolved])
  .sort(([left], [right]) => compare(left, right)))

class CanPlaceDep {
  constructor (options) {
    const { dep, target, edge, preferDedupe, parent = null, peerPath = [],
      explicitRequest = false, auditReport = null } = options
    debug(() => {
      for (const [key, value] of Object.entries({ dep, target, edge })) {
        if (!value) {
          throw new Error(`no ${key} provided to CanPlaceDep`)
        }
      }
      this._treeSnapshot = snapshot(target)
    })
    this.canPlace = null
    this.canPlaceSelf = null
    this.dep = dep
    this.target = target
    this.edge = edge
    this.explicitRequest = explicitRequest
    this.auditReport = auditReport
    this.peerPath = peerPath
    this.preferDedupe = !!preferDedupe || edge.peer
    this.parent = parent
    this.children = []
    this.isSource = target === this.peerSetSource
    this.name = edge.name
    this.current = target.children.get(this.name)
    this.targetEdge = target.edgesOut.get(this.name)
    this.conflicts = new Map()
    this.edgeOverride = !dep.satisfies(edge)
    this.canPlace = this.checkCanPlace()
    this.canPlaceSelf ||= this.canPlace
    debug(() => {
      const actual = snapshot(target)
      if (actual !== this._treeSnapshot) {
        throw Object.assign(new Error('tree changed in CanPlaceDep'), { expect: this._treeSnapshot, actual })
      }
    })
  }

  checkCanPlace () { return check(this) }
  checkCanPlaceCurrent () { return existing(this) }
  checkCanPlaceNoCurrent () { return empty(this) }

  get deepestNestingTarget () {
    return deepest(this.parent ? this.parent.deepestNestingTarget : this.edge.from, this.name)
  }

  get conflictChildren () {
    return this.allChildren.filter(child => child.canPlace === symbols.CONFLICT)
  }

  get allChildren () {
    const pending = new Set(this.children)
    for (const trial of pending) {
      for (const next of trial.children) {
        pending.add(next)
      }
    }
    return [...pending]
  }

  get top () { return this.parent ? this.parent.top : this }

  canPlacePeers (state) {
    this.canPlaceSelf = state
    if (this._canPlacePeers) {
      return this._canPlacePeers
    }
    const peerPath = [...this.peerPath, this.dep]
    let conflict = false
    for (const edge of this.dep.edgesOut.values()) {
      if (!descend(edge, peerPath)) {
        continue
      }
      const dep = edge.to
      const target = deepest(this.target, dep.name)
      const child = new CanPlaceDep({ dep, target, parent: this, edge,
        peerPath, auditReport: this.auditReport, preferDedupe: true })
      debug(() => {
        if (this.children.some(other => other.dep === child.dep)) {
          throw new Error('checking same dep repeatedly')
        }
      })
      this.children.push(child)
      conflict ||= child.canPlace === symbols.CONFLICT
    }
    this._canPlacePeers = conclude(state, conflict)
    return this._canPlacePeers
  }

  get peerSetSource () { return this.parent ? this.parent.peerSetSource : this.edge.from }
  get peerEntryEdge () { return this.top.edge }

  static get CONFLICT () { return symbols.CONFLICT }
  static get OK () { return symbols.OK }
  static get REPLACE () { return symbols.REPLACE }
  static get KEEP () { return symbols.KEEP }

  get description () {
    const { canPlace } = this
    return (canPlace && canPlace.description) || canPlace
  }
}

module.exports = CanPlaceDep
