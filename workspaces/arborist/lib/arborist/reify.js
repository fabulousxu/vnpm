'use strict'

const save = require('../../../arb-reify-save.cjs')
const failure = require('../../../arb-reify-failure.cjs')
const trees = require('../../../arb-reify-trees.cjs')

module.exports = Base => class Reifier extends Base {
  #state = { retiredPaths: {}, linkedActual: null };

  [Symbol.for('loadTrees')] (options) {
    return trees.load(this, options)
  }

  [Symbol.for('diffTrees')] () {
    return trees.diff(this, this.#state)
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
