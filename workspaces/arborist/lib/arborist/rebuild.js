'use strict'

const scope = require('../../../arb-rebuild-scope.cjs')
const { check } = require('../../../arb-bin-check.cjs')
const { bins } = require('../../../arb-bin-links.cjs')
const { collect, review, queue } = require('../../../arb-rebuild-queue.cjs')
const script = require('../../../arb-rebuild-script.cjs')
const operations = { bins, collect, review, queue, script }

// A rebuild can be followed by another rebuild on the same Arborist.
// The queues and the old-lock decision belong to the instance.
module.exports = Base => class Builder extends Base {
  #state = scope.create()

  async [Symbol.for('checkBins')] (node) {
    return check(this, node)
  }

  async rebuild (options = {}) {
    return scope.run(this, this.#state, operations, options)
  }
}
