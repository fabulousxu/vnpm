'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const slot = require('./arb-node-slots.cjs')
const Edge = require('./arborist/lib/edge.js')
const rules = call('arb.nodeDeps', null)
const spaces = new WeakMap()

const loadSpaces = node => {
  const ws = spaces.get(node)
  if (ws) {
    for (const [name, path] of ws.entries()) {
      new Edge({ from: node, name, spec: `${rules.prefix}${path}`, type: rules.workspace })
    }
  }
}
const add = (node, declarations, type, accept) => {
  for (const [name, spec] of Object.entries(declarations || {})) {
    const prior = node.edgesOut.get(name)
    if (choose(rules.register, {
      absent: () => !prior, ordinary: () => prior.type !== rules.workspace,
    })) {
      new Edge({ from: node, name, spec, type, accept: accept[name] })
    }
  }
}

module.exports = debug => class NodeDeps {
  get workspaces () {
    return spaces.has(this) ? spaces.get(this) : null
  }

  set workspaces (next) {
    const current = spaces.get(this)
    if (current) {
      for (const name of current.keys()) {
        if (!next.has(name)) {
          this.edgesOut.get(name).detach()
        }
      }
    }
    spaces.set(this, next)
    loadSpaces(this)
    this[slot.load]()
  }

  get package () {
    return this[slot.pkg]
  }

  set package (pkg) {
    for (const edge of this.edgesOut.values()) {
      edge.detach()
    }
    this[slot.cached] = null
    if (!choose(rules.valid, { present: () => pkg, object: () => typeof pkg === 'object' })) {
      debug(() => { throw new Error(rules.invalidPackage) })
      pkg = {}
    }
    this[slot.pkg] = pkg
    loadSpaces(this)
    this[slot.load]()
    this.edgesIn.forEach(edge => edge.reload(true))
  }

  [slot.load] () {
    const peers = this.package.peerDependencies
    const accept = this.package.acceptDependencies || {}
    if (choose(rules.peers, {
      present: () => peers, object: () => typeof peers === 'object', modern: () => !this.legacyPeerDeps,
    })) {
      const meta = this.package.peerDependenciesMeta || {}
      const groups = Object.fromEntries(rules.peerOrder.map(type => [type, {}]))
      for (const [name, spec] of Object.entries(peers)) {
        const group = choose(rules.peerKind, { optional: () => meta[name]?.optional })
        groups[group][name] = spec
      }
      for (const type of rules.peerOrder) {
        add(this, groups[type], type, accept)
      }
    }
    for (const [field, type] of rules.ordinary) {
      add(this, this.package[field], type, accept)
    }
    const { globalTop, isTop, path, sourceReference } = this
    const { globalTop: global, isTop: top, path: p } = sourceReference || {}
    if (choose(rules.dev, {
      top: () => isTop, local: () => !globalTop, path: () => path, outside: () => !this.isInStore,
      original: () => !sourceReference, sourceTop: () => top, sourceLocal: () => !global, sourcePath: () => p,
    })) {
      const [field, type] = rules.development
      add(this, this.package[field], type, accept)
    }
  }
}
