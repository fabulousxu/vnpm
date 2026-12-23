'use strict'

const { inspect } = require('node:util')
const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const relpath = require('./relpath.js')
const compare = new Intl.Collator('en').compare
const rules = call('arb.printable', null)
const byName = ([a], [b]) => compare(a, b)
const issue = ({ code, path }) => path ? { code, path } : { code }

class Edge {
  constructor (edge) {
    this.type = edge.type
    this.name = edge.name
    this.spec = edge.rawSpec || '*'
    if (edge.rawSpec !== edge.spec) {
      this.override = edge.spec
    }
    if (edge.error) {
      this.error = edge.error
    }
    if (edge.peerConflicted) {
      this.peerConflicted = edge.peerConflicted
    }
  }
}

// Read fields in template order, including the second read of a
// truthy property. A present value can itself stringify to empty text.
const text = (edge, out) => {
  const from = out ? null : edge.from || null
  const src = from === null ? null : `${from}`
  return call('arb.printable', [out, `${edge.type}`, `${edge.name}`, `${edge.spec}`,
    src, out && edge.override ? `${edge.override}` : null,
    out && edge.to ? '' + edge.to : null, edge.error ? '' + edge.error : null, !!edge.peerConflicted])
}

class EdgeOut extends Edge {
  constructor (edge) {
    super(edge)
    this.to = edge.to && edge.to.location
  }

  [inspect.custom] () {
    return text(this, true)
  }
}

class EdgeIn extends Edge {
  constructor (edge) {
    super(edge)
    this.from = edge.from && edge.from.location
  }

  [inspect.custom] () {
    return text(this, false)
  }
}

const absent = Symbol()
const read = {
  copy: (tree, key) => tree[key],
  alias: (tree, key, out) => tree[key] && tree[key] !== out.name ? tree[key] : absent,
  present: (tree, key) => tree[key] ? tree[key] : absent,
  differentPath: (tree, key, out) => tree[key] !== out.path ? tree[key] : absent,
  nonNull: (tree, key) => tree[key] !== null ? tree[key] : absent,
  flag: (tree, key) => tree[key] ? true : absent,
  mixed: tree => choose(rules.mixed, {
    devOptional: () => tree.devOptional, dev: () => tree.dev, optional: () => tree.optional,
  }) ? true : absent,
  bundler: tree => tree.inDepBundle ? tree.getBundler().location : absent,
  bundleDependencies: tree => {
    const names = tree.package && tree.package.bundleDependencies
    return names && names.length ? names : absent
  },
  singleError: tree => tree.error ? issue(tree.error) : absent,
  errors: tree => tree.errors && tree.errors.length ? tree.errors.map(issue) : absent,
  overrides: tree => tree.overrides
    ? new Map([...tree.overrides.ruleset.values()].map(r => [r.key, r.value])) : absent,
  edgesOut: tree => tree.edgesOut.size
    ? new Map([...tree.edgesOut.entries()].sort(byName).map(([k, e]) => [k, new EdgeOut(e)])) : absent,
  edgesIn: tree => tree.edgesIn.size ? new Set([...tree.edgesIn]
    .sort((a, b) => compare(a.from.location, b.from.location)).map(e => new EdgeIn(e))) : absent,
  workspaces: tree => tree.workspaces && tree.workspaces.size
    ? new Map([...tree.workspaces.entries()].map(([k, v]) => [k, relpath(tree.root.realpath, v)])) : absent,
  fsChildren: (tree, key, out, path) => tree.fsChildren.size ? new Set([...tree.fsChildren]
    .sort((a, b) => compare(a.path, b.path)).map(n => printableTree(n, path))) : absent,
  children: (tree, key, out, path) => tree.children.size ? new Map([...tree.children.entries()]
    .sort(byName).map(([k, n]) => [k, printableTree(n, path)])) : absent,
}

class ArboristNode {
  constructor (tree, path) {
    for (const [key, op, name] of rules.fields) {
      const value = read[op](tree, key, this, path)
      if (value !== absent) {
        this[name] = value
      }
    }
  }
}

class ArboristVirtualNode extends ArboristNode {
  constructor (tree, path) {
    super(tree, path)
    this.sourceReference = printableTree(tree.sourceReference, path)
  }
}

class ArboristLink extends ArboristNode {
  constructor (tree, path) {
    super(tree, path)
    this.target = printableTree(tree.target, path)
  }
}

const types = { link: ArboristLink, virtual: ArboristVirtualNode, ordinary: ArboristNode }
const printableTree = (tree, path = []) => {
  if (!tree) {
    return tree
  }
  const C = types[choose(rules.kind, { link: () => tree.isLink, virtual: () => tree.sourceReference })]
  if (path.includes(tree)) {
    return Object.assign(Object.create(C.prototype), { location: tree.location })
  }
  path.push(tree)
  return new C(tree, path)
}

module.exports = printableTree
