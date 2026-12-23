'use strict'

// Observe the original private partition via its real queue traversal.
// Each selected path is on the removal list. Neither implementation
// touches packages or creates links or subprocesses here.
const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const scope = require('../../workspaces/arb-rebuild-scope.cjs')
const original = old('@npmcli/arborist/lib/arborist/rebuild.js')(class {})
const removed = Symbol.for('trashList')
const collect = async (arb, state, nodes) => {
  for (const node of nodes) {
    assert(arb[removed].has(node.path))
  }
  return []
}
const ops = {
  collect,
  review: (arb, rows) => assert.deepEqual(rows, []),
  async queue (arb, state, nodes, type) {
    process.emit('time', 'start', 'build:queue')
    const entries = await collect(arb, state, nodes)
    if (scope.strict(arb)) {
      ops.review(arb, entries, type)
    }
    process.emit('time', 'end', 'build:queue')
  },
  async script (arb, state, event) { assert.deepEqual(state.queues[event], []) },
  async bins (arb, state) { assert.deepEqual(state.queues.bin, []) },
}
const current = class {
  rebuild (options) { return scope.run(this, scope.create(), ops, options) }
}

const trial = (mask, failure) => async (Api, effects) => {
  const record = key => {
    effects.push(key)
    if (failure === key) {
      throw new Error('stop at ' + key)
    }
  }
  const arb = new Api()
  const create = (id, target, store = false) => ({
    get isStoreLink () { record(id + ':store'); return store },
    get isLink () { record(id + ':link'); return !!target },
    get target () { record(id + ':target'); return target || this },
    get path () { record(id + ':visit'); return id },
    get isProjectRoot () { record(id + ':root'); return id === 'root' },
  })
  const root = create('root')
  const a = create('a')
  const b = create('b')
  const store = create('store', b, true)
  const link = create('link', a)
  const other = create('other', store)
  const entries = [store, link, root, a, store, b, link, other, b]
  const tree = { inventory: new Proxy(entries, { get (array, key) {
    if (['filter', 'values'].includes(key)) {
      record(key)
    }
    return array[key]
  } }) }
  arb[removed] = new Set(['root', 'a', 'b', 'store', 'link', 'other'])
  const workspaces = mask & 32 ? ['x'] : []
  arb.options = {
    global: !!(mask & 1), ignoreScripts: !!(mask & 2), binLinks: !!(mask & 4),
    strictAllowScripts: !!(mask & 8), workspacesEnabled: !(mask & 16),
    workspaces, includeWorkspaceRoot: !!(mask & 64), dangerouslyAllowAllScripts: !!(mask & 128),
    rebuildBundle: false,
  }
  arb.loadActual = async () => { record('load'); return tree }
  arb.excludeWorkspacesDependencySet = input => {
    assert.equal(input, tree)
    record('exclude')
    return new Set([a, link, b, store])
  }
  arb.workspaceDependencySet = (input, names, include) => {
    assert.equal(input, tree)
    assert.equal(names, workspaces)
    record('include:' + include)
    return new Set([...(include ? [root] : []), link, store])
  }
  const time = (op, name) => record(op + ':' + name)
  process.on('time', time)
  try {
    const nodes = mask & 256 ? entries.values() : undefined
    return await arb.rebuild({ nodes, handleOptionalFailure: !!(mask & 64) })
  } finally {
    process.off('time', time)
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 512; mask++) {
    const { state, effects } = await compare(trial(mask))
    assert(!state.error)
    if ((mask & 6) === 2) {
      assert.deepEqual(effects, [])
    }
    assert(!effects.includes('store:link'))
    if (mask === 0 || mask === 1) {
      assert.deepEqual(effects.filter(key => key.endsWith(':visit')), mask
        ? ['root:visit', 'a:visit', 'b:visit', 'store:visit', 'link:visit', 'other:visit']
        : ['root:visit', 'b:visit', 'link:visit', 'other:visit'])
    }
  }
  for (const key of ['load', 'values', 'start:build', 'a:store', 'link:target', 'start:build:deps',
    'start:build:links', 'end:build:queue', 'end:build', 'exclude', 'include:false']) {
    const mask = key === 'exclude' ? 16 : key === 'include:false' ? 32 : 0
    const { state } = await compare(trial(mask, key))
    assert.equal(state.error.message, 'stop at ' + key)
  }
  for (const arg of [{}, [], 'links', false, 1, ['store']]) {
    const { state } = await protect(() => call('arb.rebuildScope', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-rebuild-scope', 'arborist/rebuild', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
