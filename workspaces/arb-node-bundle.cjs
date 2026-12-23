'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const slot = require('./arb-node-slots.cjs')
const rules = call('arb.nodeBundle', null)

module.exports = class NodeBundle {
  getBundler (seen = new Set()) {
    const array = Array.isArray(seen)
    let parent, ancestor
    const source = choose(rules.search, {
      seen: () => array ? seen.includes(this) : seen.has(this),
      visit: () => {
        if (array) {
          seen.push(this)
        } else {
          seen.add(this)
        }
        parent = this[slot.parent]
        return parent
      },
      inherited: () => (ancestor = parent.getBundler(seen)),
      explicit: () => {
        const list = parent.package?.bundleDependencies
        return Array.isArray(list) && list.includes(this.name)
      },
    })
    if (source === 'ancestor') {
      return ancestor
    }
    if (source === 'parent') {
      return parent
    }
    if (source === 'incoming') {
      for (const edge of this.edgesIn) {
        const owner = edge.from.getBundler(seen)
        if (choose(rules.matches, { found: () => owner, parent: () => owner === parent })) {
          return owner
        }
      }
    }
    return null
  }

  get inBundle () {
    return !!this.getBundler()
  }

  get inDepBundle () {
    const found = this.getBundler()
    return choose(rules.dependency, { found: () => found, other: () => found !== this.root })
  }
}
