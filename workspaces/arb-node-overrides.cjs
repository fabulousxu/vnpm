'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const slot = require('./arb-node-slots.cjs')
const OverrideSet = require('./arborist/lib/override-set.js')
const rules = call('arb.nodeOverrides', null)

const equal = (node, get) => choose(rules.removed, {
  scope: () => node.overrides,
  equal: () => node.overrides.isEqual(get()),
})

module.exports = class NodeOverrides {
  get overridden () {
    if (!choose(rules.enabled, {
      scope: () => this.overrides, value: () => this.overrides.value,
      name: () => this.overrides.name === this.name,
    })) {
      return false
    }
    for (const edge of this.edgesIn) {
      if (choose(rules.applied, {
        scope: () => edge.overrides, name: () => edge.overrides.name === this.name,
        version: () => edge.overrides.value === this.version,
        different: () => !edge.overrides.isEqual(edge.from.overrides),
      })) {
        return true
      }
    }
    return false
  }

  assertRootOverrides () {
    if (choose(rules.verify, { project: () => this.isProjectRoot, scope: () => this.overrides })) {
      for (const edge of this.edgesOut.values()) {
        if (choose(rules.conflict, {
          changed: () => edge.spec !== edge.rawSpec, literal: () => !edge.spec.startsWith('$'),
        })) {
          call('arb.nodeOverrides', ['conflict', `${edge.name}`, `${edge.rawSpec}`])
        }
      }
    }
  }

  addEdgeOut (edge) {
    if (this.overrides) {
      edge.overrides = this.overrides.getEdgeRule(edge)
    }
    this.edgesOut.set(edge.name, edge)
  }

  recalculateOutEdgesOverrides () {
    for (const edge of this.edgesOut.values()) {
      edge.reload(true)
      if (edge.to) {
        edge.to.updateOverridesEdgeInAdded(edge.overrides)
      }
    }
  }

  updateOverridesEdgeInRemoved (prior) {
    if (!equal(this, () => prior)) {
      return false
    }
    let next
    for (const candidate of this.edgesIn) {
      next = next && candidate.overrides
        ? OverrideSet.findSpecificOverrideSet(candidate.overrides, next)
        : candidate.overrides
    }
    if (this.overrides.isEqual(next)) {
      return false
    }
    this.overrides = next
    if (this.overrides) {
      this.recalculateOutEdgesOverrides()
    }
    return true
  }

  updateOverridesEdgeInAdded (incoming) {
    let selected
    const action = choose(rules.added, {
      incoming: () => incoming, current: () => this.overrides,
      equal: () => this.overrides.isEqual(incoming),
      choose: () => (selected = OverrideSet.findSpecificOverrideSet(this.overrides, incoming)),
      same: () => this.overrides.isEqual(selected),
    })
    if (action === 'keep') {
      return false
    }
    if (action === 'conflict') {
      process.emit('log', 'silly', rules.diagnostic, this.name)
      return
    }
    this.overrides = action === 'adopt' ? incoming : selected
    this.recalculateOutEdgesOverrides()
    return true
  }

  deleteEdgeIn (edge) {
    this.edgesIn.delete(edge)
    if (edge.overrides) {
      this.updateOverridesEdgeInRemoved(edge.overrides)
    }
  }

  addEdgeIn (edge) {
    if (!equal(this, () => edge.overrides)) {
      this.updateOverridesEdgeInAdded(edge.overrides)
    }
    this.edgesIn.add(edge)
    if (this.root.meta) {
      this.root.meta.addEdge(edge)
    }
  }

  [slot.reload] (name, start = this.location) {
    if (!choose(rules.nonempty, {
      edges: () => this.edgesOut.size, children: () => this.children.size, fsChildren: () => this.fsChildren.size,
    })) {
      return
    }
    const edge = this.edgesOut.get(name)
    const direct = edge && edge.to &&
      edge.to.location === call('arb.nodeOverrides', ['location', `${start}`, `${edge.name}`])
    const same = edge && this.resolve(name) === edge.to
    if (choose(rules.reload, { edge: () => edge, direct: () => direct, different: () => !same })) {
      edge.reload(true)
    }
    for (const child of this.children.values()) {
      child[slot.reload](name, start)
    }
    for (const child of this.fsChildren) {
      child[slot.reload](name, start)
    }
  }
}
