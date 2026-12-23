'use strict'

const globalBin = require('../../../arb-global-bin.cjs')
const entry = require('../../../arb-reify-entry.cjs')
const session = require('../../../arb-ideal-session.cjs')
const AuditReport = require('../audit-report.js')
const submit = Symbol('submitQuickAudit')
const trash = require('../../../arb-reify-trash.cjs')
const build = require('../../../arb-reify-build.cjs')
const restore = require('../../../arb-reify-restore.cjs')
const loadBundles = require('../../../arb-reify-bundles.cjs')
const { unpack } = require('../../../arb-reify-unpack.cjs')
const reifyNode = require('../../../arb-reify-node.cjs')
const sparse = require('../../../arb-reify-sparse.cjs')
const paths = require('../../../arb-reify-path.cjs')
const retire = require('../../../arb-reify-retire.cjs')
const save = require('../../../arb-reify-save.cjs')
const failure = require('../../../arb-reify-failure.cjs')
const trees = require('../../../arb-reify-trees.cjs')

module.exports = Base => class Reifier extends Base {
  #state = {
    globalBins: new Map(), retiredPaths: {}, retiredUnchanged: {}, retiredObstacles: new Map(), linkedActual: null,
    bundleUnpacked: new Set(), bundleMissing: new Set(),
    validated: new Set(), sparseDirs: new Set(), sparseRoots: new Set(), createdLinks: new Set(),
  }

  constructor (options) {
    super(options)
    this[Symbol.for('trashList')] = new Set()
    this[Symbol.for('bundledPayloadPaths')] = new Set()
  }

  async reify (options = {}) {
    this.#state.globalBins.clear()
    // Reuse a lazy JSON channel for archive decisions during installation.
    // Building the ideal tree and transferring bytes keep their own lifetimes.
    return session(() => entry.reify(this, this.#state, options, () => this[submit]()))
  }

  [submit] () {
    return entry.quick(this, this.#state, AuditReport)
  }

  [Symbol.for('loadTrees')] (options) {
    return trees.load(this, options)
  }

  [Symbol.for('diffTrees')] () {
    return trees.diff(this, this.#state)
  }

  [Symbol.for('addNodeToTrashList')] (node, retire = false) {
    return failure.mark(this, this.#state, node, retire)
  }

  [Symbol.for('retireShallowNodes')] () {
    return retire.start(this, this.#state)
  }

  [Symbol.for('renamePath')] (from, to, retried = false) {
    const bin = this.#state.globalBins.get(from)
    return bin ? globalBin.move(this, bin, from, to) : paths.move(this, from, to, retried)
  }

  [Symbol.for('rollbackRetireShallowNodes')] (error, failures = []) {
    return retire.rollback(this, this.#state, error, failures)
  }

  [Symbol.for('createSparseTree')] () {
    return sparse.create(this, this.#state)
  }

  async [Symbol.for('rollbackCreateSparseTree')] (error) {
    return sparse.rollback(this, this.#state, error)
  }

  [Symbol.for('reifyNode')] (node) {
    return reifyNode(this, this.#state, node)
  }

  [Symbol.for('handleOptionalFailure')] (node, task) {
    return failure.handle(this, node, task)
  }

  [Symbol.for('loadBundlesAndUpdateTrees')] (depth = 0, groups) {
    return loadBundles(this, this.#state, depth, groups)
  }

  [Symbol.for('unpackNewModules')] () {
    return unpack(this, this.#state)
  }

  [Symbol.for('moveBackRetiredUnchanged')] () {
    return restore.start(this, this.#state)
  }

  [Symbol.for('moveContents')] (node, fromPath) {
    return restore.contents(this, node, fromPath)
  }

  [Symbol.for('rollbackMoveBackRetiredUnchanged')] (error) {
    return restore.rollback(this, this.#state, error)
  }

  [Symbol.for('build')] () {
    return build(this)
  }

  async [Symbol.for('removeTrash')] () {
    return trash.empty(this, this.#state)
  }

  async [Symbol.for('saveIdealTree')] (options) {
    return save(this, options)
  }
}
