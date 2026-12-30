'use strict'

const { call, problem, unpack } = require('./bridge.cjs')
const tree = require('./tree-options.cjs')
const { callSync } = require('./exec-pure.cjs')
const prepare = opts => tree.prepare(opts, callSync, 'exec.options')

// Lean's actual tree projects isTop directly. An injected Arborist
// inventory instead exposes a live depth getter, as read by libnpmexec.
const projectedTop = new WeakMap()
const atRoot = node => projectedTop.get(node) ?? !node.depth

class Inventory extends Map {
  query (field, name) {
    if (field !== 'packageName') {
      throw problem('ENOTSUP', 'Expected a packageName inventory query')
    }
    return new Set(Array.from(this.values()).filter(n => n.packageName && n.packageName === name))
  }
}

const load = async (path, opts) => {
  if (opts.actualTree) {
    return opts.actualTree
  }
  if (opts.root || opts.filter !== undefined) {
    throw problem('ENOTSUP', 'A custom root or filesystem filter requires Arborist node callbacks')
  }
  const [events, frame] = await call('exec.actual', {
    path,
    global: !!opts.global, installLinks: !!opts.installLinks, legacyPeerDeps: !!opts.legacyPeerDeps,
    installStrategy: opts.installStrategy === 'linked' ? 'linked' : undefined,
    lockfileVersion: opts.lockfileVersion, forceActual: !!opts.forceActual,
    ignoreMissing: !!opts.ignoreMissing, ignoreExtension: !!opts.ignoreExtension,
    extensionFile: opts.extensionFile,
  })
  for (const event of events) {
    process.emit(...event)
  }
  let rows
  try {
    rows = unpack(frame)
  } catch (error) {
    if (typeof error.errno === 'number') {
      // Node creates errno before code, syscall, and path.
      throw Object.assign(new Error(error.message), { errno: error.errno }, error)
    }
    throw error
  }
  const inventory = new Inventory()
  for (const [location, name, dir, realpath, pkgid, top, pkg] of rows) {
    const node = { location, name, path: dir, realpath, pkgid, isTop: top,
      package: pkg, packageName: pkg.name || null }
    projectedTop.set(node, top)
    inventory.set(location, node)
  }
  return { inventory }
}

module.exports = { prepare, load, atRoot }
