'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.idealLinks', null)

// Delete before inspecting the live entry. Processing a target can
// publish another link into this same set during the current pass.
module.exports = (arb, state) => {
  for (const link of state.linkNodes) {
    state.linkNodes.delete(link)
    if (choose(rules.skip, {
      unplaced: () => link.root !== arb.idealTree,
      external: () => {
        const tree = arb.idealTree.target
        return !link.target.isDescendantOf(tree)
      },
      nofollow: () => !state.follow,
    })) {
      continue
    }
    const unseen = choose(rules.unseen, {
      parent: () => link.target.parent, fsParent: () => link.target.fsParent,
      fresh: () => !state.depsSeen.has(link.target),
    })
    if (choose(rules.queue, {
      follow: () => state.follow, orphan: () => !link.target.parent,
      detached: () => !link.target.fsParent, unseen: () => unseen,
    })) {
      if (link.overrides) {
        link.target.updateOverridesEdgeInAdded(link.overrides)
      }
      arb.addTracker(rules.tracker, link.target.name, link.target.location)
      state.depsQueue.push(link.target)
    }
  }
  return state.depsQueue.length > 0
}
