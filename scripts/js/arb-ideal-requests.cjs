'use strict'

// Exercise the complete user request phase between process time events.
// test/arborist/build-ideal-tree.js add, remove, global updates, workspaces.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { files, write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const native = require('../../workspaces/arb-ideal-requests.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist/lib/index.js')
const pacote = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))('pacote')
const resolved = Symbol.for('resolvedAdd')
const root = { name: 'project', version: '1.0.0' }
const path = write(resolve('project'), {
  'package.json': JSON.stringify(root),
  'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
  node_modules: { a: {}, q: {}, '@s': { t: {} }, hidden: {} },
})

const trial = (mask, change) => async (api, effects) => {
  const before = files(path)
  const arb = new original({ path, offline: true, ignoreExtension: true })
  const Api = api === native ? current : original
  const options = structuredClone(change)
  const nodes = ['project', 'one', 'two'].map((name, i) => new Api.Node({
    path: i === 0 ? path : resolve(path, name),
    pkg: { name, dependencies: { a: '1', b: '1' }, devDependencies: { q: '^2' } },
  }))
  const prior = nodes.map(n => n.edgesOut.get('a'))
  const ready = new Error('start user requests')
  const done = new Error('end user requests')
  const depsQueue = []
  const requests = new Set()
  let selected
  const manifest = async (spec, options) => {
    effects.push(['manifest', spec.raw, options._isRoot, arb[resolved].length])
    if (spec.name === 'absent') {
      throw new Error('no such tag')
    }
    return { name: spec.name, version: '2.1.3' }
  }
  const clock = (event, key) => {
    if (key !== 'idealTree:userRequests') {
      return
    }
    if (event === 'start' && !selected) {
      const names = mask & 1 ? ['one', 'two'] : []
      arb.options.workspaces = names
      arb.options.global = !!(mask & 4)
      arb.options.includeWorkspaceRoot = !!(mask & 2)
      arb[Symbol.for('updateNames')] = mask & 8 ? ['a', 'q', '@s/t'] : []
      arb[Symbol.for('updateAll')] = !!(mask & 16)
      arb.idealTree = nodes[0]
      selected = names.length ? [] : [nodes[0]]
      arb.workspaceNodes = (tree, list) => {
        assert.equal(tree, nodes[0])
        assert.equal(list, names)
        effects.push(['workspace', list])
        selected = [nodes[2], nodes[1]]
        return selected
      }
      if (mask & 32) {
        const report = new Map([['a', { nodes: [] }]])
        report.topVulns = new Map()
        arb.auditReport = report
      }
      if (api === native) {
        throw ready
      }
    }
    effects.push([event, key])
    if (event === 'end') {
      throw done
    }
  }
  const oldFetch = pacote.manifest
  pacote.manifest = manifest
  process.on('time', clock)
  try {
    try {
      try {
        await arb.buildIdealTree(options)
      } catch (e) {
        if (e !== ready) {
          throw e
        }
        await api(arb, { depsQueue, requests, manifest }, options)
      }
      assert.fail('missing end of user requests')
    } catch (e) {
      if (e !== done) {
        throw e
      }
    }
    if (api === native) {
      assert.equal(depsQueue.length, selected.length)
      for (const [i, node] of selected.entries()) {
        assert.equal(depsQueue[i], node)
      }
    }
    return selected.map(n => nodes.indexOf(n))
  } finally {
    process.off('time', clock)
    pacote.manifest = oldFetch
    const explicit = api === native ? requests : arb.explicitRequests
    effects.push(['resolved', arb[resolved].map(s => [s.name, s.rawSpec, nodes.indexOf(s.tree)])])
    effects.push(['requests', [...explicit].map(edge => edge && [nodes.indexOf(edge.from), edge.action,
      edge.name, edge.rawSpec, edge.from.edgesOut.get(edge.name) === edge])])
    effects.push(['tree', nodes.map((n, i) => [n.package, n.edgesOut.get('a') === prior[i],
      [...n.edgesOut.values()].map(e => [e.name, e.type, e.rawSpec, e.from === n])])])
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 64; mask++) {
    if ((mask & 5) === 5) {
      const { state } = await compare(api => {
        const Api = api === native ? current : original
        return new Api({ path, global: true, workspaces: ['one', 'two'], offline: true,
          includeWorkspaceRoot: !!(mask & 2), update: mask & 16 ? true : mask & 8 ? ['a'] : [],
          audit: !!(mask & 32) })
      })
      assert.equal(state.error.message, 'Cannot operate on workspaces in global mode')
      continue
    }
    for (const change of [{}, { add: [], rm: [] }, { rm: ['a', 'q', 'a'] }, { add: ['a@2', 'a@3'] },
      { rm: ['a'], add: ['a@2', 'n@*'], saveBundle: true },
      { add: ['a@latest', 'b@2'], saveType: 'optional' },
      { add: ['a@2', 'q@3'], rm: ['q'], saveType: 'peerOptional' }]) {
      const { state } = await compare(trial(mask, change))
      assert(state.value)
    }
    for (const change of [{ rm: ['b'], add: ['a@1', 'absent@latest'] }, { add: [null] }]) {
      const { state } = await compare(trial(mask, change))
      assert(state.error)
    }
  }
  for (const arg of [1, true, 'project', {}, [], ['delete']]) {
    const { state } = await protect(() => call('arb.idealRequests', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-requests', 'ideal-requests', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
