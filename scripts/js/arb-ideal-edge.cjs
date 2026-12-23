'use strict'

// test/arborist/build-ideal-tree.js. Focus on the advisory second range
// and on virtual-root copies. This fixture has exactly one peer request.
const assert = require('node:assert/strict')
const { join } = require('node:path')
const { sample, original } = require('./arb-ideal-context.cjs')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')

const demand = async (arb, state, fromEdge, node, required) => {
  if (node.name === 'x') {
    assert.equal(required.has(node), true)
    const parent = node.parent
    const advisory = node.edgesOut.get('y')
    const chosen = await fromEdge(parent.edgesOut.get('y'), parent, advisory, required)
    assert.equal(chosen, parent.children.get('y'))
    assert.equal(required.has(chosen), advisory.type === 'peer')
    if (!advisory.valid) {
      advisory.peerConflicted = true
    }
  }
  return node
}

const tests = async (compare, protect) => {
  for (const main of ['*', '^1', '^2', '>=1']) {
    for (const peer of ['*', '^1', '^2', '~2.0.0']) {
      for (let mask = 0; mask < 32; mask++) {
        const options = {
          force: true, global: !!(mask & 1), installLinks: !!(mask & 2),
          strictPeerDeps: !!(mask & 4),
        }
        const { state, effects } = await compare(sample({
          options, pkg: { dependencies: { x: '*', y: main } },
          setup: (Api, owner) => {
            if (mask & 8) {
              new Api.Link({ name: 'other', parent: owner, realpath: join(owner.path, 'linked'),
                pkg: { name: 'other', version: '1.0.0' } })
              new Api.Node({ parent: owner, pkg: { name: 'ordinary', version: '1.0.0' } })
            }
          },
          manifest: ({ name, rawSpec }) => name === 'x'
            ? { name, version: '1.0.0', peerDependencies: { y: peer },
                peerDependenciesMeta: { y: { optional: !!(mask & 16) } } }
            : { name, version: rawSpec === '^1' ? '1.0.0' : '2.0.0' },
        }))
        assert(state.value)
        assert.equal(effects[0][0], 'x@*')
        assert.equal(effects.length === 1, options.global)
      }
    }
  }
  for (const arg of [1, false, '', [], {}, ['required'], [true, false]]) {
    const { state } = await protect(() => call('arb.idealEdge', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-edge', 'ideal-edge', demand, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
