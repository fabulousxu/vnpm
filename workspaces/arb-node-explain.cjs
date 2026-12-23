'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const slot = require('./arb-node-slots.cjs')
const rules = call('arb.nodeExplain', null)

const incoming = node => {
  const selected = []
  for (const edge of node.edgesIn) {
    if (choose(rules.keep, { valid: () => edge.valid, project: () => edge.from.isProjectRoot })) {
      selected.push(edge)
    }
  }
  return selected
}

module.exports = class NodeExplain {
  explain (edge = null, seen = []) {
    if (this[slot.cached]) {
      return this[slot.cached]
    }
    return (this[slot.cached] = this[slot.explain](edge, seen))
  }

  [slot.explain] (edge, seen) {
    const read = {
      project: () => this.isProjectRoot, source: () => this.sourceReference,
      top: () => this.isTop, errors: () => this.errors.length,
      name: () => this.packageName, version: () => this.package.version,
      cycle: () => seen.includes(this), specified: () => edge,
    }
    if (choose(rules.root, read)) {
      return { location: this.path }
    }
    const result = {
      name: choose(rules.label, read) ? this.packageName : this.name,
      version: this.package.version,
    }
    if (choose(rules.invalid, read)) {
      result.errors = this.errors.length ? this.errors : [new Error(rules.error)]
      result.package = this.package
    }
    if (this.root.sourceReference) {
      const { name, version } = this.root.package
      result.whileInstalling = { name, version, path: this.root.sourceReference.path }
    }
    const action = choose(rules.finish, read)
    if (action === 'delegate') {
      return this.sourceReference.explain(edge, seen)
    }
    if (action === 'stop') {
      return result
    }
    result.location = this.location
    result.isWorkspace = this.isWorkspace
    const path = seen.concat(this)
    // Take a snapshot of eligible edges before explaining the first one.
    // A getter or user-defined explanation can mutate the remaining edges.
    result.dependents = []
    for (const item of action === 'one' ? [edge] : incoming(this)) {
      result.dependents.push(item.explain(path))
    }
    if (this.linksIn.size) {
      result.linksIn = [...this.linksIn].map(link => link[slot.explain](edge, path))
    }
    return result
  }
}
