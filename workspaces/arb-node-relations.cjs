'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { parse } = require('./arb-spec.cjs')
const Edge = require('./arborist/lib/edge.js')
const gather = require('./arborist/lib/gather-dep-set.js')
const rules = call('arb.nodeRelations', null)
const compare = (op, a, b) => call('arb.nodeRelations', [
  op, typeof a, typeof a === 'string' ? a : '', typeof b, typeof b === 'string' ? b : '',
])

module.exports = Node => class NodeRelations {
  matches (node) {
    let last
    const read = {
      self: () => node === this, name: () => node.name === this.name,
      link: () => this.isLink, otherLink: () => (last = node.isLink),
      leftRoot: () => this.isProjectRoot, rightRoot: () => node.isProjectRoot,
      leftHash: () => this.integrity, rightHash: () => node.integrity,
      leftURL: () => this.resolved, rightURL: () => node.resolved,
      leftName: () => (last = this.packageName), rightName: () => (last = node.packageName),
      sameName: () => (last = this.packageName === node.packageName),
      leftVersion: () => (last = this.version), rightVersion: () => (last = node.version),
    }
    const finish = {
      yes: () => true, no: () => false, last: () => last,
      target: () => this.target.matches(node.target),
      path: () => this.path === node.path, integrity: () => this.integrity === node.integrity,
      resolved: () => this.resolved === node.resolved, version: () => this.version === node.version,
    }
    return finish[choose(rules.identity, read)]()
  }

  satisfies (requested) {
    if (requested instanceof Edge) {
      return this.name === requested.name && requested.satisfiedBy(this)
    }
    const { name = this.name, rawSpec: spec } = parse(requested)
    return this.name === name && this.satisfies(new Edge({
      from: new Node({ path: this.root.realpath }), type: 'prod', name, spec,
    }))
  }

  canReplace (node, ignorePeers) {
    return node.canReplaceWith(this, ignorePeers)
  }

  canReplaceWith (node, ignorePeers) {
    if (!choose(rules.candidate, {
      name: () => node.name === this.name, package: () => node.packageName === this.packageName,
      deps: () => this.edgesOut.size, incoming: () => node.overrides,
      equal: () => node.overrides.isEqual(this.overrides), absent: () => !this.overrides,
    })) {
      return false
    }
    const ignored = new Set(ignorePeers)
    const group = gather([this], edge => choose(rules.keep, {
      other: () => edge.to !== this, valid: () => edge.valid,
    }))
    for (const edge of this.edgesIn) {
      if (!choose(rules.permits, {
        nested: () => !this.isTop, sibling: () => edge.from.parent === this.parent,
        peer: () => edge.peer, ignored: () => ignored.has(edge.from.name),
        internal: () => group.has(edge.from), satisfied: () => edge.satisfiedBy(node),
      })) {
        return false
      }
    }
    return true
  }

  canDedupe (preferDedupe = false, explicitRequest = false) {
    let other
    return choose(rules.dedupe, {
      unbundled: () => !this.inDepBundle,
      parent: () => this.resolveParent, grand: () => this.resolveParent.resolveParent,
      unused: () => this.edgesIn.size === 0,
      found: () => (other = this.resolveParent.resolveParent.resolve(this.name)),
      same: () => other.matches(this), replace: () => other.canReplace(this),
      prefer: () => preferDedupe, equal: () => compare('eq', other.version, this.version),
      ordinary: () => !this.overridden, newer: () => compare('gt', other.version, this.version),
      explicit: () => explicitRequest,
    })
  }
}
