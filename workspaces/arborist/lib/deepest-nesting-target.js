'use strict'

const { call } = require('../../arb-client.cjs')
const checks = call('arb.nesting', null)

module.exports = (start, name) => {
  for (const target of start.ancestry()) {
    for (const [key, stop] of checks) {
      let value
      if (key === 'peer') {
        const edge = target.edgesOut.get(name)
        value = edge && edge.peer
      } else {
        value = target[key]
      }
      if (!!value === stop) {
        return target
      }
    }
  }
}
