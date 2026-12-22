'use strict'

const t = require('tap')
const deepest = require('../vnpm-adapter/workspaces/arborist/lib/deepest-nesting-target.js')

t.test('stop iteration without probing beyond the current boundary', t => {
  const peer = { resolveParent: {}, edgesOut: new Map([['x', { peer: true }]]) }
  const target = { resolveParent: {}, globalTop: true }
  const root = { isProjectRoot: true }
  for (const selected of [root, target, {}, { resolveParent: {}, edgesOut: new Map([['x', {}]]) }]) {
    let closed = false
    const start = {
      * ancestry () {
        try {
          yield peer
          yield selected
          throw new Error('unexpected ancestor')
        } finally {
          closed = true
        }
      },
    }
    t.equal(deepest(start, 'x'), selected)
    t.ok(closed)
  }
  t.equal(deepest({ ancestry: () => [peer] }, 'x'), undefined)
  t.equal(deepest({ ancestry: () => [peer] }, 'y'), peer)
  t.end()
})
