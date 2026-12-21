'use strict'

const { relative } = require('node:path')
const { callSync } = require('../../bridge.cjs')
const { prepare } = require('../../tree-options.cjs')
const { slot, apply } = require('./values.js')

// Build a finite table of identities. Cycles and shared subgraphs point
// into the table. Only metadata used by the Lean traversal crosses stdin.
const capture = (tree, opts) => {
  const ids = new Map()
  const objects = []
  const add = value => {
    if (!ids.has(value)) {
      ids.set(value, String(objects.length))
      objects.push(value)
    }
    return ids.get(value)
  }
  add(tree)
  const selected = []
  if (opts?.workspaces?.length) {
    prepare(opts)
    if (!tree.workspaces) {
      process.emit('log', 'warn', 'workspaces', 'filter set, but no workspaces present')
    }
  }
  if (opts?.workspaces?.length && tree.workspaces) {
    for (const name of opts.workspaces) {
      const path = tree.workspaces.get(name)
      if (path) {
        const found = tree.inventory.get(relative(tree.realpath, path))
        if (found) {
          selected.push(add(found))
        } else {
          process.emit('log', 'warn', 'workspaces', name + ' in filter set, but no workspace folder present')
        }
      } else {
        process.emit('log', 'warn', 'workspaces', name + ' in filter set, but not in workspaces')
      }
    }
  }
  const rows = []
  for (const node of objects) {
    const targets = []
    const workspaceEdges = []
    const extra = []
    const edges = node && node.edgesOut && node.edgesOut.values()
    if (edges) {
      for (const edge of edges) {
        if (edge?.to) {
          targets.push(add(edge.to.target || edge.to))
          if (selected.length) {
            workspaceEdges.push(add(edge.to))
            if (edge.to.isLink) {
              workspaceEdges.push(add(edge.to.target))
            }
          }
        }
      }
    }
    if (selected.length && node?.children) {
      for (const child of node.children.values()) {
        if (child?.extraneous) {
          extra.push(add(child))
        }
      }
    }
    rows.push({ pkg: node?.package, targets, workspaceEdges, extra })
  }
  return { rows, selected, tree }
}

const encode = (input, countOnly) => {
  const { rows, selected, tree } = input
  const data = rows.map(({ pkg, targets, workspaceEdges, extra }) => {
    const funding = pkg?.funding
    const items = Array.isArray(funding) ? funding : [funding]
    const slots = Array.prototype.map.call(items, value => slot(value, true))
    return [String(pkg?.name), String(pkg?.version), Boolean(pkg?.version),
      [Array.isArray(funding), Boolean(funding), slots], Boolean(pkg), targets, workspaceEdges, extra]
  })
  return [Boolean(countOnly), Boolean(rows[0].pkg?.name), Boolean(tree?.name), selected, data]
}

const materialize = ({ tree, rows }, result) => {
  const [length, name, root, deps, table] = result
  if (result.length === 1) {
    return { length }
  }
  const trailing = Symbol('trailingDependencies')
  const rendered = new Map()
  const group = entries => {
    const target = Object.create(null)
    for (const [key, id] of Object.entries(entries)) {
      if (!rendered.has(id)) {
        throw new Error('Invalid dependency reference')
      }
      target[key] = rendered.get(id)
    }
    return target
  }
  const attach = (target, id, [version, action], [entries, promoted]) => {
    const { pkg } = rows[id ?? 0]
    if (version) {
      target.version = pkg.version
    }
    if (action !== null) {
      const funding = pkg.funding
      target.funding = apply(Array.isArray(funding) ? funding : [funding], action)
    }
    if (id === null || Object.keys(entries).length || promoted) {
      const deps = group(entries)
      if (promoted) {
        deps[trailing] = group(promoted)
      }
      target.dependencies = deps
    }
    return target
  }
  for (const [id, details, children] of table) {
    rendered.set(id, attach({}, id, details, children))
  }
  const target = { length }
  target.name = name === 'package' ? rows[0].pkg.name : name === 'name' ? tree.name : tree && tree.path
  return attach(target, null, root, deps)
}

function readTree (tree, opts) {
  const input = capture(tree, opts)
  return materialize(input, callSync('fund.readTree', encode(input, opts?.countOnly)))
}

module.exports = { readTree, capture, encode, materialize }
