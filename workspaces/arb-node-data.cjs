'use strict'

const { resolve, dirname } = require('node:path')
const { call } = require('./arb-client.cjs')
const { folderName } = require('./arb-lock-meta.cjs')
const choose = require('./arb-decision.cjs')
const slot = require('./arb-node-slots.cjs')
const Names = require('./arborist/lib/case-insensitive-map.js')
const Inventory = require('./arborist/lib/inventory.js')
const OverrideSet = require('./arborist/lib/override-set.js')
const consistentResolve = require('./arborist/lib/consistent-resolve.js')
const rules = call('arb.nodeData', null)
const globals = new WeakMap()
const metadata = new WeakMap()

// package-json syncNormalize operates on the original object in sloppy
// mode. Use Reflect so a frozen property alone is not an exception.
const remove = (obj, key) => Reflect.deleteProperty(Object(obj), key)
const normalize = pkg => {
  const id = `${pkg.name ?? ''}@${pkg.version ?? ''}`
  if (choose(rules.identify, { name: () => pkg.name, version: () => pkg.version })) {
    Reflect.set(pkg, '_id', id)
  }
  if (choose(rules.migrate, {
    absent: () => pkg.bundleDependencies === undefined, old: () => pkg.bundledDependencies !== undefined,
  })) {
    Reflect.set(pkg, 'bundleDependencies', pkg.bundledDependencies)
  }
  remove(pkg, 'bundledDependencies')
  const bd = pkg.bundleDependencies
  const action = choose(rules.bundle, {
    none: () => bd === false, all: () => bd === true, value: () => bd,
    object: () => typeof bd === 'object', array: () => Array.isArray(bd),
    present: () => 'bundleDependencies' in pkg,
  })
  if (action === 'empty') {
    Reflect.set(pkg, 'bundleDependencies', [])
  } else if (action === 'dependencies') {
    Reflect.set(pkg, 'bundleDependencies', Object.keys(pkg.dependencies || {}))
  } else if (action === 'keys') {
    Reflect.set(pkg, 'bundleDependencies', Object.keys(bd))
  } else if (action === 'delete') {
    remove(pkg, 'bundleDependencies')
  }
  const ov = pkg.overrides
  if (!choose(rules.overrides, {
    missing: () => ov === undefined, present: () => ov, object: () => typeof ov === 'object',
    plain: () => !Array.isArray(ov), populated: () => Object.keys(ov).length,
  })) {
    remove(pkg, 'overrides')
  }
  if (choose(rules.optional, {
    deps: () => pkg.dependencies, optional: () => pkg.optionalDependencies,
    object: () => typeof pkg.optionalDependencies === 'object',
  })) {
    for (const name in pkg.optionalDependencies) {
      remove(pkg.dependencies, name)
    }
    if (!Object.keys(pkg.dependencies).length) {
      remove(pkg, 'dependencies')
    }
  }
  const scripts = choose(rules.scripts, {
    missing: () => pkg.scripts === undefined, object: () => typeof pkg.scripts === 'object',
  })
  if (scripts === 'filter') {
    for (const name in pkg.scripts) {
      if (typeof pkg.scripts[name] !== 'string') {
        remove(pkg.scripts, name)
      }
    }
  } else if (scripts === 'delete') {
    remove(pkg, 'scripts')
  }
  if (choose(rules.funding, { value: () => pkg.funding, string: () => typeof pkg.funding === 'string' })) {
    Reflect.set(pkg, 'funding', { url: pkg.funding })
  }
  return pkg
}

class NodeData {
  get global () {
    const root = slot.roots.get(this)
    return root === this ? globals.get(this) : root.global
  }

  get meta () { return metadata.get(this) }
  set meta (value) {
    metadata.set(this, value)
    if (value) {
      value.add(this)
    }
  }
}

const initialize = (node, options) => {
  const {
    children, dev = true, devOptional = true, dummy = false, error, extraneous = true,
    fsChildren, fsParent, global = false, inert = false, installLinks = false, integrity,
    isInStore = false, legacyPeerDeps = false, linksIn, loadOverrides = false, meta, name,
    optional = true, overrides, packageExtensionsApplied = null, npmExtensionApplied = null,
    parent, patched = null, path, peer = true, realpath, resolved, root, sourceReference = null,
  } = options
  node.queryContext = {}
  globals.set(node, global)
  node.errors = error ? [error] : []
  node.isInStore = isInStore
  node.sourceReference = sourceReference
  const source = choose(rules.source, {
    given: () => sourceReference, present: () => options.pkg, object: () => typeof options.pkg === 'object',
  })
  node[slot.pkg] = source === 'source' ? sourceReference.package : normalize(source === 'pkg' ? options.pkg : {})
  node.name = name || folderName(path || node.package.name || realpath) || node.package.name || null
  node.path = path ? resolve(path) : null
  if (!choose(rules.allowed, {
    named: () => node.name, path: () => node.path, systemRoot: () => node.path === dirname(node.path),
  })) {
    throw new TypeError(rules.missingName)
  }
  node.realpath = node.isLink ? resolve(realpath) : node.path
  node.resolved = resolved || null
  if (!node.resolved) {
    const value = consistentResolve(node.package._resolved)
    if (choose(rules.resolved, {
      value: () => value, other: () => !/^file:/.test(value), unknown: () => !node.package._where,
    })) {
      node.resolved = value
    }
  }
  node.integrity = integrity || node.package._integrity || null
  node.patched = patched || null
  node.packageExtensionsApplied = packageExtensionsApplied
  node.npmExtensionApplied = npmExtensionApplied
  node.installLinks = installLinks
  node.legacyPeerDeps = legacyPeerDeps
  node.children = new Names()
  node.fsChildren = new Set()
  node.inventory = new Inventory()
  node.tops = new Set()
  node.linksIn = new Set(linksIn || [])
  const flags = { dev, optional, devOptional, peer, extraneous }
  for (const key of dummy ? rules.dummy : rules.regular) {
    node[key] = key === 'dummy' ? !!dummy : dummy ? false : flags[key]
  }
  node.inert = inert
  node.edgesIn = new Set()
  node.edgesOut = new Names()
  const mode = choose(rules.overrideMode, {
    explicit: () => overrides, load: () => loadOverrides, entries: () => Object.keys(node.package.overrides || {}).length,
  })
  if (mode === 'given') {
    node.overrides = overrides
  } else if (mode === 'load') {
    node.overrides = new OverrideSet({ overrides: node.package.overrides })
  }
  node.meta = meta
  return { parent, fsParent, root, children, fsChildren }
}

const unlink = node => {
  for (const link of node.linksIn) {
    link[slot.target] = null
    node.linksIn.delete(link)
  }
}

// First transition of root assignment after removing old metadata.
// Pathless nodes keep their incoming links and bypass inventory lookup.
const prepare = (node, root) => {
  const ready = choose(rules.attach, {
    path: () => node.path, rootReal: () => root.realpath, rootPath: () => root.path,
  })
  slot.roots.set(node, ready ? node : root)
  if (ready) {
    unlink(node)
  }
  return ready
}

module.exports = { initialize, normalize, NodeData, prepare, unlink }
