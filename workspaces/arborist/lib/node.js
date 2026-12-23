'use strict'

const { inspect } = require('node:util')
const debug = require('./debug.js')
const printableTree = require('./printable.js')
const treeCheck = require('./tree-check.js')
const { construct, create } = require('../../arb-node-root.cjs')

class Node {
  constructor (options) {
    construct(this, options, Node)
  }

  querySelectorAll (query, opts) { return require('./query-selector-all.js')(this, query, opts) }
  toJSON () { return printableTree(this) }
  [inspect.custom] () { return this.toJSON() }
}

// Keep the public methods on Node.prototype, including their getters,
// setters and the shared symbols that Link overrides.
for (const fragment of [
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
  const descriptors = Object.getOwnPropertyDescriptors(fragment.prototype)
  delete descriptors.constructor
  Object.defineProperties(Node.prototype, descriptors)
}

module.exports = Node
