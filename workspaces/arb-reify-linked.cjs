'use strict'

const { existsSync, realpathSync } = require('node:fs')
const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const Shrinkwrap = require('./arborist/lib/shrinkwrap.js')
const { IsolatedNode, IsolatedLink } = require('./arborist/lib/isolated-classes.js')
const rules = call('arb.reifyLinked', null)
const copy = node => node.isLink ? new IsolatedLink(node) : new IsolatedNode(node)

// Present only matching filesystem entries to Diff. The original
// inventory and name-based lookup are still needed for workspace scopes.
const flatten = (ideal, actual) => {
  const entries = new Map()
  for (const child of ideal.children.values()) {
    const link = () => child.isLink
    if (choose(rules.exclude, {
      known: () => entries.has(child.path), absent: () => !existsSync(child.path), link,
      store: () => child.resolved?.startsWith(rules.store), missing: () => !existsSync(child.realpath),
      mismatch: () => realpathSync(child.path) !== realpathSync(child.realpath),
    })) {
      continue
    }
    const item = copy(child)
    if (choose(rules.redirect, { link, present: () => entries.has(child.realpath) })) {
      item.target = entries.get(child.realpath)
    }
    entries.set(child.path, item)
  }
  const byName = actual.children.get.bind(actual.children)
  const byPath = entries.get.bind(entries)
  entries.get = key => byPath(key) || byName(key)

  const result = copy(actual)
  result.root = result
  result.binPaths = actual.binPaths
  result.children = entries
  result.edgesOut = actual.edgesOut
  result.fsChildren = new Set()
  result.integrity = actual.integrity
  result.inventory = actual.inventory
  return result
}

const save = async (arb, tree) => {
  const path = tree.realpath
  const meta = new Shrinkwrap({
    path, hiddenLockfile: true, lockfileVersion: rules.version, resolveOptions: arb.options,
  })
  meta.reset()
  meta.filename = resolve(path, rules.file)
  const entries = new Set()
  const containers = new Set()
  for (const node of tree.children.values()) {
    if (choose(rules.include, { physical: () => !node.isUndeclaredWorkspaceLink })) {
      entries.add(node)
      const parent = call('arb.reifyLinked', node.location)
      if (parent) {
        containers.add(parent)
      }
    }
  }
  for (const member of tree.fsChildren) {
    entries.add(member)
  }
  for (const node of entries) {
    meta.add(node)
  }
  for (const parent of containers) {
    meta.data.packages[parent] = {}
  }
  await meta.save()
}

module.exports = { flatten, save }
