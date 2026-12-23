'use strict'

const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const spec = require('./arb-spec.cjs')
const consistentResolve = require('./arborist/lib/consistent-resolve.js')
const { overrideResolves } = require('./arborist/lib/override-resolves.js')
const relpath = require('./arborist/lib/relpath.js')
const rules = call('arb.legacyWrite', null)
const decide = (...args) => call('arb.legacyWrite', args)
const compare = new Intl.Collator('en').compare

const incoming = node => [...node.edgesIn].filter(edge => edge.valid).sort((a, b) => {
  const [x, left] = decide('rank', a.from.location)
  const [y, right] = decide('rank', b.from.location)
  return x - y || compare(left, right)
})[0]

const asSpec = url => {
  try {
    return spec.parse(url)
  } catch (error) {
    spec.recover(error)
    return {}
  }
}

const describe = (state, node, lock) => {
  const edge = incoming(node)
  const source = asSpec(consistentResolve(node.resolved, state.path, state.path, true))
  const request = edge ? spec.resolve(node.name, edge.spec, edge.from.realpath) : source
  const [saved, git, keep] = decide('source', request.type || '', source.type || '')
  const op = choose(rules.version, {
    link: () => node.isLink, saved: () => saved, git: () => git,
    root: () => node.isRoot, package: () => node.package, name: () => node.packageName,
    different: () => node.packageName !== node.name, version: () => node.version,
  })
  if (op === 'link') {
    lock.version = 'file:' + relpath(state.path, node.realpath)
  } else if (op === 'saved') {
    lock.version = request.saveSpec
  } else if (op === 'git') {
    lock.version = node.resolved
    if (request.raw) {
      lock.from = request.raw
    }
  } else if (op === 'alias') {
    lock.version = 'npm:' + node.packageName + '@' + node.version
  } else if (op === 'version') {
    lock.version = node.version
  }
  if (node.inDepBundle) {
    lock.bundled = true
  }
  if (node.resolved && !node.isLink && keep) {
    lock.resolved = overrideResolves(node.resolved, state.resolveOptions)
  }
  if (node.integrity) {
    lock.integrity = node.integrity
  }
  const flags = choose(rules.flags, { extra: () => node.extraneous, link: () => node.isLink })
  if (flags === 'extraneous') {
    lock.extraneous = true
  } else if (flags === 'ordinary') {
    const read = { dev: () => node.dev, optional: () => node.optional, devOptional: () => node.devOptional }
    for (const key of rules.keys) {
      if (key === 'devOptional' ? choose(rules.mixed, read) : node[key]) {
        lock[key] = true
      }
    }
  }
}

const requires = (state, node, lock) => {
  const target = node.target
  const mode = choose(rules.requires, { any: () => target.edgesOut.size > 0, tree: () => node === state.tree })
  if (mode === 'root') {
    lock.requires = true
  } else if (mode === 'dependencies') {
    const items = {}
    for (const [name, edge] of [...target.edgesOut.entries()]) {
      const { spec, peer } = edge
      if (!peer) {
        items[name] = spec.startsWith('file:')
          ? decide('requires', resolve(node.realpath), spec) : spec
      }
    }
    lock.requires = items
  }
}

// A realpath is excluded only on its current branch. A sibling link to
// the same target still contributes its own complete dependency record.
const legacy = (state, node, lock, ancestors = []) => {
  if (state.tree === node) {
    lock.name = node.packageName || node.name
    if (node.version) {
      lock.version = node.version
    }
  }
  describe(state, node, lock)
  requires(state, node, lock)
  const { children } = node.target
  if (!children.size) {
    delete lock.dependencies
  } else {
    const next = [...ancestors, node.realpath]
    const deps = {}
    let written = false
    for (const [name, child] of children.entries()) {
      if (!ancestors.includes(child.realpath)) {
        deps[name] = legacy(state, child, {}, next)
        written = true
      }
    }
    if (written) {
      lock.dependencies = deps
    }
  }
  return lock
}

module.exports = legacy
