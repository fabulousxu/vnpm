'use strict'

// test/arborist/build-ideal-tree.js. Exercise recursive peer choices,
// optional providers, existing and missing peers, and conflict reports.
const assert = require('node:assert/strict')
const { sample, original } = require('./arb-ideal-context.cjs')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const loadPeers = require('../../workspaces/arb-ideal-peers.cjs')

const tests = async (compare, protect) => {
  let accepted = 0
  let conflicts = 0
  for (const main of [null, '*', '^1', '^2']) {
    for (const provider of [null, '1.0.0', '2.0.0']) {
      for (let mask = 0; mask < 64; mask++) {
        const options = {
          force: !!(mask & 1), strictPeerDeps: !!(mask & 2),
          installLinks: !!(mask & 4),
        }
        const { state, effects } = await compare(sample({
          options, pkg: { dependencies: { x: '*', ...(main ? { y: main } : {}) } },
          setup: (Api, owner) => {
            if (provider) {
              new Api.Node({ parent: owner, pkg: { name: 'y', version: provider } })
            }
          },
          manifest: ({ name, rawSpec }) => {
            if (name === 'x') {
              return { name, version: '1.0.0', peerDependencies: { z: '1', y: '^1' },
                peerDependenciesMeta: { y: { optional: !!(mask & 8) } } }
            }
            if (name === 'z') {
              return { name, version: '1.0.0', peerDependencies: { y: mask & 16 ? '^2' : '^1' } }
            }
            assert.equal(name, 'y')
            if (mask & 32) {
              throw Object.assign(new Error('missing fixture'), { code: 'ENOENT' })
            }
            return { name, version: rawSpec === '^1' ? '1.0.0' : '2.0.0' }
          },
        }))
        assert.equal(effects[0][0], 'x@*')
        if (state.error) {
          assert.equal(state.error.name, 'Error')
          assert.equal(state.error.message, 'unable to resolve dependency tree')
          assert.equal(state.error.properties[1][0][3][1], 'ERESOLVE')
          assert.equal(options.force, false)
          conflicts++
        } else {
          assert(state.value)
          accepted++
        }
      }
    }
  }
  assert(conflicts > 0)
  assert(accepted > 0)
  assert.equal(accepted + conflicts, 768)
  for (const arg of [1, false, '', [], {}, ['pending'], [null], [true, false]]) {
    const { state } = await protect(() => call('arb.idealPeers', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-peers', 'ideal-peers', loadPeers, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
