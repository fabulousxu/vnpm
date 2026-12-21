'use strict'

const { call, unpack } = require('../../bridge.cjs')
const { prepare } = require('../../tree-options.cjs')
const { isValidFunding, normalizeFunding } = require('./values.js')
const { capture, encode, materialize, readTree } = require('./tree.js')

const restore = ([name, path, realpath, workspaces, rows]) => {
  const inventory = new Map()
  for (const [key, pkg, , link, , extraneous] of rows) {
    inventory.set(key, {
      package: pkg,
      edgesOut: new Map(),
      children: new Map(),
      isLink: link !== null,
      extraneous,
    })
  }
  for (const [key, , edges, link, parent] of rows) {
    const node = inventory.get(key)
    if (link !== null) {
      node.target = inventory.get(link)
    }
    if (parent !== null) {
      inventory.get(parent).children.set(key, node)
    }
    for (const [index, dest] of edges.entries()) {
      node.edgesOut.set(index, { to: inventory.get(dest) })
    }
  }
  const root = inventory.get('')
  Object.assign(root, { inventory, name, path, realpath })
  if (workspaces.length) {
    root.workspaces = new Map(workspaces)
  }
  return root
}

const actual = async (path, opts) => {
  if (opts.actualTree) {
    return opts.actualTree
  }
  if (opts.root || opts.filter !== undefined) {
    throw Object.assign(new Error('A custom root or filesystem filter requires Arborist node callbacks'), {
      code: 'ENOTSUP',
    })
  }
  const [events, frame] = await call('fund.read', {
    path,
    global: Boolean(opts.global),
    installLinks: Boolean(opts.installLinks),
    installStrategy: opts.installStrategy === 'linked' ? 'linked' : undefined,
    legacyPeerDeps: Boolean(opts.legacyPeerDeps),
    lockfileVersion: opts.lockfileVersion,
    forceActual: Boolean(opts.forceActual),
    ignoreMissing: Boolean(opts.ignoreMissing),
    ignoreExtension: Boolean(opts.ignoreExtension),
    extensionFile: opts.extensionFile,
  })
  for (const event of events) {
    process.emit(...event)
  }
  return restore(unpack(frame))
}

async function read (opts) {
  if (opts === undefined) {
    opts = {}
  }
  const path = prepare(opts)
  const tree = await actual(path, opts)
  const graph = capture(tree, opts)
  return materialize(graph, await call('fund.readTree', encode(graph, opts.countOnly)))
}

module.exports = { read, readTree, normalizeFunding, isValidFunding }
