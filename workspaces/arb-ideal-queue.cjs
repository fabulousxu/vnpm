'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.idealQueue', null)
const compare = new Intl.Collator('en').compare

const order = (left, right) => {
  const difference = left.depth - right.depth
  const priority = choose(rules.priority, {
    shallower: () => difference < 0, deeper: () => difference > 0,
  })
  return priority === 'first' ? -1 : priority === 'last' ? 1 : compare(left.path, right.path)
}

class DepsQueue {
  #items = []
  #sorted = true

  get length () {
    return this.#items.length
  }

  push (node) {
    if (choose(rules.insert, { present: () => this.#items.includes(node) }) === 'append') {
      this.#items.push(node)
      this.#sorted = false
    }
  }

  pop () {
    if (choose(rules.take, { sorted: () => this.#sorted }) === 'sort') {
      this.#items.sort(order)
      this.#sorted = true
    }
    return this.#items.shift()
  }
}

// Match the visit-only treeverse descent. Visit a node before reading its
// children for the next wave. Siblings are popped in reverse edge order.
const seed = (arb, state, tree) => {
  const stack = [tree]
  const seen = new Set()
  while (stack.length) {
    const node = stack.pop()
    if (seen.has(node)) {
      continue
    }
    seen.add(node)
    for (const edge of node.edgesOut.values()) {
      if (choose(rules.problem, {
        peerOptional: () => edge.type === 'peerOptional', readOnly: () => arb.options.save === false,
        unchanged: () => !state.requestedTreeMutation,
        missing: () => !edge.to, invalid: () => !edge.valid,
      })) {
        state.depsQueue.push(node)
        break
      }
    }
    for (const edge of node.edgesOut.values()) {
      const child = edge.to
      if (child) {
        stack.push(child)
      }
    }
  }
}

module.exports = { DepsQueue, seed, order }
