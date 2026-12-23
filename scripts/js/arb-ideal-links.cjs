'use strict'

// test/arborist/build-ideal-tree.js. Capture the pass that runs after
// the initial queue drains and before a selected link target is expanded.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { files, write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const links = require('../../workspaces/arb-ideal-links.cjs')
const original = old('@npmcli/arborist')
const project = { name: 'project', version: '1.0.0' }
const path = write(resolve('fixture'), {
  'package.json': JSON.stringify(project),
  'package-lock.json': JSON.stringify({ ...project, lockfileVersion: 3, packages: { '': project } }),
})

const sample = mask => async (api, effects) => {
  const before = files(path)
  const follow = !!(mask & 1)
  const arb = new original({ path, offline: true, ignoreExtension: true, follow })
  const done = new Error('end')
  const changed = new Error('override failed')
  const state = { linkNodes: new Set(), depsQueue: [], depsSeen: new Set(), follow }
  let target
  let active = false
  const tracker = arb.addTracker.bind(arb)
  arb.addTracker = (...args) => {
    if (active) {
      effects.push(['tracker', ...args])
    }
    return tracker(...args)
  }
  const clock = (event, key) => {
    if (event === 'start' && key === 'idealTree:fixDepFlags') {
      throw done
    }
    if (key !== 'idealTree:#root') {
      return
    }
    if (event === 'end') {
      active = true
      if (api === links) {
        arb.finishTracker('idealTree', arb.idealTree.name, arb.idealTree.location)
        const again = api(arb, state)
        assert.equal(again, state.depsQueue.length > 0)
        if (again) {
          assert.equal(state.depsQueue[0], target)
          assert.equal(state.depsQueue.length, 1)
        }
        throw done
      }
      return
    }
    const root = arb.idealTree
    const override = { name: 'x', value: '^2' }
    state.depsSeen.add(root)
    target = mask & 2 ? root : { name: 'target', location: 'local',
      get package () { throw done } }
    target.isDescendantOf = tree => {
      assert.equal(tree, root)
      effects.push('descendant')
      return !!(mask & 4)
    }
    Object.defineProperties(target, {
      parent: { get () { effects.push('parent'); return mask & 8 ? root : null } },
      fsParent: { get () { effects.push('fsParent'); return mask & 16 ? root : null } },
    })
    target.updateOverridesEdgeInAdded = value => {
      assert.equal(value, override)
      effects.push('apply')
      if (mask & 32) {
        throw changed
      }
    }
    const link = {
      isLink: true, isWorkspace: true,
      get root () { effects.push('root'); return mask & 64 ? {} : root },
      get target () { if (active) { effects.push('target') } return target },
      get overrides () { effects.push('override'); return mask & 128 ? override : undefined },
    }
    const edges = [{ to: link, valid: true, name: 'x' }]
    if (mask & 256) {
      edges.push({ to: link, valid: true, name: 'alias' })
    }
    state.linkNodes.add(link)
    Object.defineProperty(root, 'edgesOut', { value: edges })
  }
  process.on('time', clock)
  let failed = false
  try {
    try {
      await arb.buildIdealTree()
      assert.fail('link pass ended without a boundary')
    } catch (e) {
      if (e !== done) {
        throw e
      }
    }
  } catch (error) {
    assert.equal(error, changed)
    failed = true
  } finally {
    process.off('time', clock)
    assert.deepEqual(files(path), before)
  }
  if (api === links) {
    assert.equal(state.linkNodes.size, 0)
  }
  return [failed, target === arb.idealTree, Object.keys(arb.idealTree.package)]
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 512; mask++) {
    const { state, effects } = await compare(sample(mask))
    assert(state.value)
    assert.equal(effects.filter(effect => effect === 'root').length, 1)
  }
  for (const arg of [1, true, '', [], {}, ['queue'], [null]]) {
    const { state } = await protect(() => call('arb.idealLinks', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-links', 'ideal-links', links, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
