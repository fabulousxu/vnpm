'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, write } = require('./arb-tree.cjs')
const native = require('../../workspaces/arb-ideal-checks.cjs')
const Arborist = old('@npmcli/arborist')

const root = { name: 'test', version: '1.0.0' }
const path = write(resolve('fixture'), {
  'package.json': JSON.stringify(root),
  'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
})

const fixture = (mask, events, overrides) => {
  const make = (id, optional, fields = {}) => {
    const pkg = { _id: id + '@1.0.0', name: id, version: '1.0.0', ...fields }
    let inert = id === 'a' && !!(mask & 4)
    const node = {
      get optional () { events.push([id, 'optional']); return optional },
      get package () { events.push([id, 'package']); return pkg },
      get isRoot () { events.push([id, 'root']); return id === 'a' && !!(mask & 8) },
      shouldOmit (omit) {
        events.push([id, 'omit', ...omit])
        return id === 'a' && omit.has('dev')
      },
      get inert () { events.push([id, 'inert']); return inert },
      set inert (value) { events.push([id, 'set', value]); inert = value },
      edgesIn: new Set(), edgesOut: new Map(),
    }
    return node
  }
  const a = make('a', !!(mask & 1), {
    devEngines: mask & 16 ? {} : undefined,
    engines: { node: mask & 32 ? '>=10' : '*', npm: mask & 64 ? '^7' : '*' },
    os: mask & 128 ? ['other'] : ['linux', 'other'], ...overrides,
  })
  const b = make('b', true)
  const c = make('c', true)
  const d = make('d', true)
  const edge = (from, to, optional) => {
    const e = { from, to, optional }
    from.edgesOut.set(e, e)
    to.edgesIn.add(e)
  }
  edge(b, a, !!(mask & 256))
  edge(a, c, false)
  edge(d, c, false)
  const nodes = [a, b, c, d]
  return { inventory: { values () { events.push(['values']); return nodes.values() } }, nodes }
}

// Both trials create the same empty fixture with the pinned public builder.
// At the end of flag calculation substitute a live inventory. Only one trial
// enters the original private check. In the other the adapter runs at that
// boundary and stops the builder before its own checks. The next option read
// (after validation, before patches) is the success boundary for the former.
const sample = (mask, overrides) => async (api, effects) => {
  const tree = fixture(mask, effects, overrides)
  const arb = new Arborist({ path, offline: true, ignoreExtension: true })
  const before = files(path)
  const done = new Error('checked')
  let reached = 0
  const time = (action, name) => {
    effects.push([action, name])
    if (action === 'end' && name === 'idealTree:fixDepFlags') {
      reached++
      arb.idealTree = tree
      Object.assign(arb.options, {
        nodeVersion: '1.2.3', npmVersion: '6.0.1', os: mask & 512 ? 'other' : 'linux',
        omit: mask & 2 ? ['dev', 'dev', 'peer'] : undefined, engineStrict: !!(mask & 1024),
        force: !!(mask & 2048),
      })
      Object.defineProperty(arb.options, 'allowUnusedPatches', {
        get () { assert.equal(api, Arborist); throw done },
      })
      if (api === native) {
        api.check(arb)
        throw done
      }
    }
  }
  process.on('time', time)
  try {
    await arb.buildIdealTree()
    assert.fail('missing phase boundary')
  } catch (error) {
    if (error !== done) {
      throw error
    }
    return tree.nodes.map(n => n.inert)
  } finally {
    process.off('time', time)
    assert.equal(reached, 1)
    assert.deepEqual(files(path), before)
    effects.push(['final', ...tree.nodes.map(n => n.inert)])
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 4096; mask++) {
    await compare(sample(mask))
  }
  for (const pkg of [{ os: true }, { engines: { node: [] } }, { libc: 'musl' },
    { cpu: 'no-such-cpu' }, { engines: { npm: 'invalid' }, os: 'other' }]) {
    for (const mask of [0, 1, 1024, 2048]) {
      await compare(sample(mask, pkg))
    }
  }
  for (const input of [false, [], {}, 'active', 1, [null]]) {
    const { state } = await protect(() => call('arb.idealChecks', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-checks', 'ideal-checks', native, tests, Arborist)
  .catch(error => { console.error(error); process.exitCode = 1 })
