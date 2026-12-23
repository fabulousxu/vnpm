'use strict'

const { inspect } = require('node:util')
const debug = require('./debug.js')
const printableTree = require('./printable.js')
const treeCheck = require('./tree-check.js')
const slot = require('../../arb-node-slots.cjs')
const { construct, create } = require('../../arb-node-root.cjs')

class Node {
  constructor (options) {
    construct(this, options, Node)
  }
}

class Presentation {
  querySelectorAll (query, opts) { return require('./query-selector-all.js')(this, query, opts) }
  toJSON () { return printableTree(this) }
  [inspect.custom] () { return this.toJSON() }
}

// The implementation is split by responsibility. Keep the public
// reflection order independent of the fragment boundaries and retain
// each original getter, setter and non-enumerable method descriptor.
const members = Object.create(null)
for (const fragment of [
  Presentation,
  require('../../arb-node-data.cjs').NodeData,
  require('../../arb-node-info.cjs')(debug),
  require('../../arb-node-flags.cjs'),
  require('../../arb-node-bundle.cjs'),
  require('../../arb-node-explain.cjs'),
  require('../../arb-node-bins.cjs')(process.platform === 'win32'),
  require('../../arb-node-overrides.cjs'),
  require('../../arb-node-deps.cjs')(debug),
  require('../../arb-node-relations.cjs')(Node),
  require('../../arb-node-move.cjs')(debug, treeCheck),
  create(debug, treeCheck),
]) {
  Object.assign(members, Object.getOwnPropertyDescriptors(fragment.prototype))
}
delete members.constructor

const order = [
  'meta', 'global', 'globalTop', 'workspaces', 'binPaths', 'hasInstallScript',
  'version', 'packageName', 'pkgid', 'overridden', 'package', 'explain',
  'isDescendantOf', 'shouldOmit', 'getBundler', 'inBundle', 'inDepBundle',
  'isWorkspace', 'isRoot', 'isProjectRoot', 'isRegistryDependency', 'ancestry',
  'root', 'fsParent', 'canReplaceWith', 'canReplace', 'canDedupe', 'satisfies',
  'matches', 'replaceWith', 'replace', 'parent', 'assertRootOverrides', 'addEdgeOut',
  'recalculateOutEdgesOverrides', 'updateOverridesEdgeInRemoved', 'updateOverridesEdgeInAdded',
  'deleteEdgeIn', 'addEdgeIn', 'isLink', 'target', 'depth', 'isTop', 'top', 'isFsTop',
  'fsTop', 'resolveParent', 'resolve', 'inNodeModules', 'querySelectorAll', 'toJSON',
  'resetDepFlags', 'unsetDepFlags', slot.load, slot.delist, slot.change, slot.refresh, inspect.custom,
]
for (const key of order) {
  Object.defineProperty(Node.prototype, key, members[key])
  delete members[key]
}
// The remaining methods use symbols private to the fragments.
Object.defineProperties(Node.prototype, members)

module.exports = Node
