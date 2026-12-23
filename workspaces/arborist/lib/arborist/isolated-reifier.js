'use strict'

const graph = require('../../../arb-isolated-graph.cjs')
const materialize = require('../../../arb-isolated-tree.cjs')

module.exports = Base => class IsolatedReifier extends Base {
  #state = graph.create()

  async makeIdealGraph () {
    return graph.collect(this, this.#state)
  }

  async createIsolatedTree () {
    return materialize(this, this.#state)
  }
}
