'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, graph, write } = require('./arb-tree.cjs')
const native = require('../../workspaces/arb-ideal-flags.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist/lib/index.js')
const optionalSet = old('@npmcli/arborist/lib/optional-set.js')
const suspect = Symbol.for('flagsSuspect')
const root = { name: 'fixture', version: '1.0.0' }
const path = write(resolve('fixture'), {
  'package.json': JSON.stringify(root),
  'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
})

const fix = mask => async (api, effects) => {
  const before = files(path)
  const Api = api === original ? original : current
  const group = ['dependencies', 'devDependencies', 'optionalDependencies', 'peerDependencies'][mask >> 4 & 3]
  const tree = new Api.Node({ path, pkg: { ...root, [group]: { x: '*' } } })
  const child = (name, parent, pkg = {}) => new Api.Node({
    name, parent, pkg: { name, version: '1.0.0', ...pkg }, dev: !!(mask & 64), extraneous: !!(mask & 128),
  })
  const x = child('x', tree, { dependencies: { y: '*' } })
  const y = child('y', tree)
  const extra = child('extra', tree)
  const leaf = child('leaf', extra)
  const meta = new Api.Shrinkwrap({ path })
  meta.reset()
  meta.loadedFromDisk = !!(mask & 1)
  tree.meta = meta
  const state = { mutateTree: !!(mask & 2), prune: !!(mask & 4) }
  const nodes = [tree, x, y, extra, leaf]
  for (const [i, node] of nodes.entries()) {
    for (const name of ['resetDepFlags', 'unsetDepFlags']) {
      const fn = node[name]
      node[name] = function (...args) {
        effects.push([i, name])
        return fn.apply(this, args)
      }
    }
  }
  const arb = new original({ path, offline: true, ignoreExtension: true })
  const ready = new Error('before flags')
  const done = new Error('after flags')
  const clock = (event, key) => {
    if (key === 'idealTree:buildDeps' && event === 'end' && api === native) {
      throw ready
    }
    if (key === 'idealTree:fixDepFlags') {
      effects.push([event, key])
      if (event === 'start') {
        arb.idealTree = tree
        arb[suspect] = !!(mask & 8)
      } else {
        throw done
      }
    }
  }
  process.on('time', clock)
  try {
    try {
      await arb.buildIdealTree({ rm: state.mutateTree ? ['absent'] : [], prune: state.prune })
    } catch (error) {
      if (error !== ready) {
        throw error
      }
      api.fix(arb, state)
    }
    assert.fail('missing end of flag calculation')
  } catch (error) {
    assert.equal(error, done)
    return [graph(tree, Api), nodes.map(n => [n.parent?.name, n.root === tree,
      n.extraneous, n.dev, n.peer, n.optional, n.devOptional])]
  } finally {
    process.off('time', clock)
    assert.deepEqual(files(path), before)
  }
}

const prune = (mask, failure) => async (api, effects) => {
  const entries = new Set()
  const keep = new Set()
  for (let i = 0; i < 32; i++) {
    let parent = i & 2 ? null : {}
    const item = {
      i,
      get extraneous () { effects.push(['extra', i]); return !!(i & 1) },
      get parent () { effects.push(['parent', i]); return parent },
      set parent (next) {
        assert.equal(next, null)
        effects.push(['detach', i])
        parent = next
        if (mask & 2) {
          entries.delete(item)
        }
      },
      get isProjectRoot () { effects.push(['root', i]); return !!(i & 4) },
      get inert () { effects.push(['inert', i]); return !!(i & 8) },
    }
    if (i & 16) {
      keep.add(item)
    }
    entries.add(item)
  }
  const Api = api === original ? original : current
  const result = {}
  let prepared
  const event = (...args) => {
    effects.push(args)
    if (failure === args[0]) {
      throw new Error(failure)
    }
  }
  class Probe extends Api {
    async buildIdealTree (opts) {
      event('build', opts.prune, opts.a, opts.b)
      prepared = opts
      this.idealTree = { inventory: entries }
    }
    excludeWorkspacesDependencySet (tree) {
      assert.equal(tree, this.idealTree)
      event('keep')
      return keep
    }
    [Symbol.for('addNodeToTrashList')] (node) {
      event('trash', node.i)
    }
    async reify (opts) {
      assert.equal(opts, prepared)
      event('reify', opts.prune, opts.a, opts.b)
      return result
    }
  }
  const arb = new Probe({ path, a: 1, b: 2, workspacesEnabled: !!(mask & 1) })
  const args = { prune: !!(mask & 4), b: 3 }
  const answer = api === original ? arb.prune(args) : native.prune(arb, args)
  assert(answer instanceof Promise)
  assert.equal(await answer, result)
  return [...entries].map(node => node.i)
}

// Independent composition of the public optional-set function for failures
// already recorded by the builder. Preserve the original exception object.
const failures = mask => (api, effects) => {
  const nodes = Array.from({ length: 5 }, (_, i) => ({
    optional: !!(mask & (1 << i)), errors: [new Error('failed ' + i)],
    edgesIn: new Set(), edgesOut: new Map(),
    set inert (value) { effects.push(['disable', i, value]); this.disabled = value },
    get inert () { return this.disabled },
  }))
  for (let i = 0; i < 4; i++) {
    const e = { from: nodes[i], to: nodes[i + 1], optional: !!(mask & (32 << i)) }
    e.from.edgesOut.set(i, e)
    e.to.edgesIn.add(e)
  }
  const loadFailures = new Set([...nodes].reverse())
  try {
    if (api === original) {
      for (const n of loadFailures) {
        if (!n.optional) {
          throw n.errors[0]
        }
        for (const member of optionalSet(n)) {
          member.inert = true
        }
      }
    } else {
      api.failures({ loadFailures })
    }
  } catch (e) {
    assert(nodes.some(n => n.errors[0] === e))
    throw e
  }
  return nodes.map(n => n.inert)
}

const tests = async (compare, protect) => {
  for (const meta of [{ loadedFromDisk: false }, { add: 0 }, { add: 'no' }, true]) {
    const failure = await compare(api => {
      const Api = api === original ? original : current
      const tree = new Api.Node({ path, pkg: { ...root } })
      try {
        tree.meta = meta
      } finally {
        assert.equal(tree.meta, meta)
      }
    })
    assert.equal(failure.state.error.message, 'meta.add is not a function')
  }
  for (let i = 0; i < 256; i++) {
    const result = await compare(fix(i))
    assert(result.state.value)
  }
  for (let i = 0; i < 8; i++) {
    for (const stop of [null, 'build', 'reify', 'keep', 'trash']) {
      await compare(prune(i, stop))
    }
  }
  for (let i = 0; i < 512; i++) {
    await compare(failures(i))
  }
  for (const input of [false, [], {}, 'steps', 1, [true], [1, true, false, false],
    [false, null, true, false], [true, true, '', true], [false, true, false, []]]) {
    const { state } = await protect(() => call('arb.idealFlags', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-flags', 'ideal-flags', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
