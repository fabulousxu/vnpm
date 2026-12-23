'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const load = Symbol.for('loadTrees')
const diff = Symbol.for('diffTrees')

const loader = (mask, fail) => async (Api, trace) => {
  const arb = new Api({ path: resolve('tree'), offline: true })
  const requests = new Set()
  Object.defineProperty(arb, 'explicitRequests', {
    get () { trace.push('requests'); return new Set(requests) },
  })
  let count = 0
  for (const [index, key] of ['packageLockOnly', 'dryRun', 'global'].entries()) {
    Object.defineProperty(arb.options, key, { get () {
      trace.push(key)
      if (key === 'global' && mask & 32) {
        return count++ === 0
      }
      if (mask & (1 << index)) {
        return mask & 64 ? key : true
      }
      return false
    } })
  }
  const deliver = (name, value) => {
    if (fail === name + '-throw') {
      throw new Error(fail)
    }
    return Promise.resolve().then(() => {
      trace.push('finish ' + name)
      if (fail === name) {
        throw new Error(fail)
      }
      return value()
    })
  }
  arb.buildIdealTree = options => {
    trace.push(['ideal', Object.keys(options), options.complete, options.marker])
    return deliver('ideal', () => {
      if (mask & 8) {
        requests.add({ name: 'requested' })
      }
      arb.idealTree = { edgesOut: new Map([['edge', {}]]) }
      return arb.idealTree
    })
  }
  arb.loadActual = options => {
    trace.push(['actual', Object.keys(options), options.global, options.ignoreMissing])
    return deliver('actual', () => {
      if (options.filter) {
        for (const isProjectRoot of [true, false]) {
          for (const name of ['requested', 'edge', 'other']) {
            trace.push([name, isProjectRoot, options.filter({ isProjectRoot }, name)])
          }
        }
      }
      return {}
    })
  }
  const time = (...args) => trace.push(['time', ...args])
  process.on('time', time)
  try {
    const data = {
      get marker () { trace.push('marker'); return 17 },
      get complete () { trace.push('supplied'); return 'before' },
    }
    const pending = arb[load](mask & 16 ? data : undefined)
    trace.push('returned')
    assert(pending instanceof Promise)
    return await pending
  } finally {
    await Promise.resolve()
    process.off('time', time)
  }
}

const trees = (mask, mode) => (Api, trace) => {
  const path = resolve('fixture')
  const arb = new Api({ path, offline: true, global: !!(mask & 1), packageLockOnly: !!(mask & 2),
    workspacesEnabled: !(mask & 4), includeWorkspaceRoot: !!(mask & 8) })
  const requests = mask & 16 ? ['removed', 'next', 'shared', 'missing'] : []
  Object.defineProperty(arb, 'explicitRequests', { get () {
    trace.push('requests')
    return new Set(requests.map(name => ({ name })))
  } })
  arb.options.workspaces = mode
  const ids = new Map()
  const tree = ideal => {
    const prefix = ideal ? 'i' : 'a'
    const name = ideal ? 'next' : 'removed'
    const root = new Api.Node({ path, pkg: { name: 'app', version: '1.0.0',
      dependencies: { shared: '*', [name]: '*', missing: '*' } } })
    ids.set(root, prefix)
    for (const child of [name, 'shared', 'extra']) {
      const node = new Api.Node({ parent: root, pkg: { name: child, version: ideal && mask & 32 ? '2.0.0' : '1.0.0' } })
      ids.set(node, prefix + child)
      if (child === 'shared') {
        const leaf = new Api.Node({ parent: node, pkg: { name: 'inner', version: '1.0.0' } })
        ids.set(leaf, prefix + 'inner')
      }
    }
    return root
  }
  arb.idealTree = tree(true)
  arb.actualTree = tree(false)
  const time = (...args) => trace.push(args)
  process.on('time', time)
  try {
    const result = arb[diff]()
    assert.equal(result, undefined)
    if (mask & 2) {
      assert.equal(arb.diff, null)
      return null
    }
    const id = n => ids.get(n)
    const report = (node, parent) => [
      node.action, id(node.actual), id(node.ideal), node.parent === parent,
      node.omit === arb.diff.omit, node.filterSet === arb.diff.filterSet, Object.keys(node),
      [...node.unchanged].map(id), [...node.removed].map(id),
      node.leaves.map(n => [id(n.actual), id(n.ideal), n === node]),
      node.children.map(n => report(n, node)),
    ]
    return [report(arb.diff), [...arb.diff.filterSet].map(id)]
  } finally {
    process.off('time', time)
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 128; mask++) {
    for (const fail of ['', 'ideal', 'actual', 'ideal-throw', 'actual-throw']) {
      const { state } = await compare(loader(mask, fail))
      const failed = fail && (!(mask & 1) || fail.startsWith('ideal'))
      assert.equal(state.error?.message, failed ? fail : undefined)
    }
  }
  for (let mask = 0; mask < 64; mask++) {
    for (const mode of [[], ['shared'], ['removed', 'next'], ['missing'], ['extra', 'shared', 'extra']]) {
      const { state } = await compare(trees(mask, mode))
      assert(!state.error)
    }
  }
  for (const bad of [1, true, [], {}, 'load', ['global']]) {
    const { state } = await protect(() => call('arb.reifyTrees', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-trees', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
