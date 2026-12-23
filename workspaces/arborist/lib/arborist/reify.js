'use strict'

const reifyNode = require('../../../arb-reify-node.cjs')
const sparse = require('../../../arb-reify-sparse.cjs')
const paths = require('../../../arb-reify-path.cjs')
const retire = require('../../../arb-reify-retire.cjs')
const save = require('../../../arb-reify-save.cjs')
const failure = require('../../../arb-reify-failure.cjs')
const trees = require('../../../arb-reify-trees.cjs')

module.exports = Base => class Reifier extends Base {
  #state = {
    retiredPaths: {}, linkedActual: null,
    validated: new Set(), sparseDirs: new Set(), sparseRoots: new Set(), createdLinks: new Set(),
  };

  [Symbol.for('loadTrees')] (options) {
    return trees.load(this, options)
  }

  [Symbol.for('diffTrees')] () {
    return trees.diff(this, this.#state)
  }

  [Symbol.for('reifyNode')] (node) {
    return reifyNode(this, this.#state, node)
  }

  [Symbol.for('createSparseTree')] () {
    return sparse.create(this, this.#state)
  }

  [Symbol.for('rollbackCreateSparseTree')] (error) {
    return sparse.rollback(this, this.#state, error)
  }

  [Symbol.for('renamePath')] (from, to, retried = false) {
    return paths.move(this, from, to, retried)
  }

  [Symbol.for('retireShallowNodes')] () {
    return retire.start(this, this.#state)
  }

  [Symbol.for('rollbackRetireShallowNodes')] (error, failures = []) {
    return retire.rollback(this, this.#state, error, failures)
  }

  [Symbol.for('saveIdealTree')] (options) {
    return save(this, options)
  }

  [Symbol.for('addNodeToTrashList')] (node, retire = false) {
    return failure.mark(this, this.#state, node, retire)
  }

  [Symbol.for('handleOptionalFailure')] (node, task) {
    return failure.handle(this, node, task)
  }
}
