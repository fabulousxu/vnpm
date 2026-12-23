'use strict'

const failure = require('../../../arb-reify-failure.cjs')

// Private state for retirement. Paths are only recorded at this stage.
module.exports = Base => class Reifier extends Base {
  #state = { retiredPaths: {} };

  [Symbol.for('addNodeToTrashList')] (node, retire = false) {
    return failure.mark(this, this.#state, node, retire)
  }

  [Symbol.for('handleOptionalFailure')] (node, task) {
    return failure.handle(this, node, task)
  }
}
