'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const fs = require('node:fs')
const { write, files, graph } = require('./arb-tree.cjs')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const ref = createRequire(old.resolve('@npmcli/arborist/lib/arborist/reify.js'))
const { callLimit } = ref('promise-call-limit')
const tasks = require('../../workspaces/arb-ideal-tasks.cjs')
const load = Symbol.for('loadBundlesAndUpdateTrees')
const reify = Symbol.for('reifyNode')
const diff = Symbol.for('diffTrees')
const trash = Symbol.for('trashList')
const payload = Symbol.for('bundledPayloadPaths')
const unpack = Symbol.for('unpackNewModules')
const rootPath = resolve('app')

// Exercise nonempty, empty, and skipped depths. Both constructors get
// the same transplant callback inputs, including a package-less sparse slot.
const trial = (mask, failure) => async (Api, effects) => {
  const root = {}
  const moved = new Set()
  class Probe extends Api {
    async loadActual ({ root: item, transplantFilter }) {
      effects.push(['read', item.name, item.path === this.path])
      for (const member of item.children.values()) {
        const yes = transplantFilter(member)
        effects.push(['filter', member.name, yes])
        if (yes) {
          moved.add(member)
        }
      }
      if (failure === 'read' && item.name === 'a') {
        throw new Error('read a')
      }
    }
  }
  const arb = new Probe({ path: rootPath, offline: true, audit: false })
  arb.idealTree = root
  const byName = new Map()
  const nodes = []
  const parent = { resolve: name => {
    effects.push(['resolve', name])
    return byName.get(name)
  } }
  const item = (name, opts) => {
    const path = resolve(rootPath, 'node_modules', name)
    const node = {
      name, path, root, parent, children: new Map(), package: {}, depth: 1,
      binPaths: [path + '.bin'], edgesIn: new Set(), edgesOut: new Map(), ...opts,
    }
    node.target = node
    nodes.push(node)
    return node
  }
  const link = (from, to) => {
    const edge = { from, to }
    from.edgesOut.set(to, edge)
    to?.edgesIn.add(edge)
  }
  const pkg = { bundleDependencies: ['x', 'y'] }
  const a = item('a', { package: pkg })
  const b = item('b', { package: pkg })
  const deep = item('deep', { package: pkg, depth: 3 })
  const x = item('x', { inDepBundle: true, package: mask & 1 ? { _id: 'x@1' } : {} })
  const y = item('y', { inDepBundle: true, package: mask & 2 ? { _id: 'y@1' } : {} })
  const z = item('z', { inDepBundle: true, package: { _id: 'z@1' } })
  const first = item('old-x')
  const next = item('old-y')
  const other = item('old-other')
  byName.set('x', first).set('y', next)
  link(first, next)
  link(next, other)
  link(other, null)
  if (mask & 4) {
    link(other, first)
  }
  if (mask & 8) {
    link(item('user'), other)
  }
  if (mask & 16) {
    link(item('project'), next)
  }
  a.children.set('x', x).set('y', y)
  b.children.set('x', x).set('z', z)
  if (mask & 32) {
    arb[trash].add(b.path)
  }
  if (mask & 64) {
    b.target = root
  }
  const wrap = ideal => ({ action: 'ADD', ideal, children: [] })
  const rootItem = item('root', { isProjectRoot: true, isRoot: true, package: pkg, depth: 0 })
  const changes = [wrap(null), wrap(a), wrap(b), wrap(x), wrap(y), wrap(z)]
  changes[1].children.push(wrap(deep))
  arb.diff = { action: null, ideal: rootItem, children: failure === 'empty' ? [] : changes }
  let loading = true
  arb[reify] = async node => {
    effects.push([loading ? 'open' : 'deliver', node.name])
    if (loading && (mask & 128)) {
      deep.root = null
    }
    if (failure === 'open' && node === a) {
      throw new Error('open a')
    }
    return node
  }
  arb[diff] = () => effects.push(['diff', [...arb[trash]]])
  const time = (...event) => effects.push(['time', ...event])
  process.on('time', time)
  try {
    const result = arb[load]()
    effects.push(['started', result instanceof Promise])
    await result
    loading = false
    await arb[unpack]()
  } finally {
    effects.push(['payload', [...arb[payload]], [...moved].map(n => n.name)])
    effects.push(['nodes', nodes.map(n => [n.name, n.root === root, n.extraneous])])
    effects.push(['trash', [...arb[trash]]])
    process.off('time', time)
  }
}

// Drive completion order explicitly. Reject-late reports the first
// failure in time, including a falsy reason, after active jobs settle.
const queue = (size, cores, reverse, fail) => async (Api, effects) => {
  const width = Math.max(1, cores - 1)
  const waiting = new Map()
  const errors = [false, null, 0, undefined, 'error']
  let first
  let failed = false
  const jobs = Array.from({ length: size }, (_, id) => () => {
    assert(waiting.size < width)
    effects.push(['start', id])
    return new Promise((accept, reject) => {
      waiting.set(id, () => {
        waiting.delete(id)
        effects.push(['finish', id])
        if (fail >= 0 && id >= fail) {
          if (!failed) {
            first = errors[id % errors.length]
            failed = true
          }
          reject(errors[id % errors.length])
        } else {
          accept(id)
        }
      })
    })
  })
  const p = Api === original ? callLimit(jobs, { limit: width, rejectLate: true }) : tasks(jobs, cores, true)
  const done = p.then(values => {
    assert(!failed)
    assert.deepEqual(values, Array.from({ length: size }, (_, i) => i))
    effects.push(['resolved'])
    return values
  }, reason => {
    assert(failed)
    assert.equal(reason, first)
    assert.equal(waiting.size, 0)
    effects.push(['rejected', errors.indexOf(reason)])
  })
  assert.equal(waiting.size, Math.min(width, size))
  for (let i = 0; i < size; i++) {
    const pending = [...waiting.values()]
    if (reverse === 2) {
      pending.reverse().forEach(f => f())
    } else {
      pending.at(-reverse)?.()
    }
    await Promise.resolve()
    effects.push(['tick'])
    await Promise.resolve()
    effects.push(['turn'])
  }
  assert.equal(waiting.size, 0)
  return done
}

// Let the real loadActual transplant the unpacked packages. Only delivery
// and the enclosing diff refresh are observed at controlled boundaries.
const disk = (mask, sparse) => async (Api, effects) => {
  const path = write(resolve('disk-' + mask), {})
  const version = '1.0.0'
  const pkg = { name: 'app', version, dependencies: { a: '*', ...(mask & 1 ? { x: '*' } : {}) } }
  const a = { name: 'a', version, dependencies: { x: '*', y: '*' }, bundleDependencies: ['x', 'y'] }
  const x = { name: 'x', version, dependencies: { y: '*' } }
  const y = { name: 'y', version }
  const entry = pkg => ({ 'package.json': JSON.stringify(pkg) })
  const modules = { x: sparse ? {} : entry(x) }
  if (mask & 4) {
    modules.y = entry(y)
  }
  if (mask & 8) {
    modules.z = entry({ name: 'z', version })
  }
  write(path, { ...entry(pkg), node_modules: { a: { ...entry(a), node_modules: modules } } })
  const before = files(path)
  const root = new Api.Node({ path, pkg })
  const owner = new Api.Node({ parent: root, name: 'a', pkg: a })
  const oldX = new Api.Node({ parent: root, name: 'x', pkg: { ...x, version: '2.0.0' } })
  const oldY = new Api.Node({ parent: root, name: 'y', pkg: { ...y, version: '2.0.0' } })
  // A sparse child still occupies an ideal slot. Exercise a genuine
  // outside user independently of the filesystem state.
  if (mask & 2) {
    const user = new Api.Node({ parent: root, name: 'user', pkg: {
      name: 'user', version, dependencies: { x: '*' },
    } })
    assert.equal(user.edgesOut.get('x').to, oldX)
  }
  new Api.Node({ parent: owner, name: 'x', pkg: x })
  new Api.Node({ parent: owner, name: 'y', pkg: y })
  const arb = new Api({ path, offline: true, audit: false, ignoreScripts: true })
  arb.idealTree = root
  const wrap = ideal => ({ ideal, action: 'ADD', children: [] })
  arb.diff = { ideal: root, children: [wrap(owner)] }
  arb[diff] = () => {
    effects.push(['diff', graph(root, Api), oldX.root === root, oldY.root === root])
    arb.diff = { ideal: root, children: [wrap(owner), ...Array.from(owner.children.values(), wrap)] }
  }
  arb[reify] = async node => {
    effects.push(['reify', node.location])
    return node
  }
  try {
    effects.push(['before', graph(root, Api)])
    await arb[load]()
    await arb[unpack]()
    effects.push(['after', graph(root, Api), [...arb[payload]], [...arb[trash]]])
    assert.equal(oldX.root === root, !!(mask & 1) || !!(mask & 2))
  } finally {
    assert.deepEqual(files(path), before)
    fs.rmSync(path, { recursive: true })
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 16; mask++) {
    for (const sparse of [false, true]) {
      const { state } = await compare(disk(mask, sparse))
      assert(!state.error)
    }
  }
  for (const failure of [null, 'read', 'open', 'empty']) {
    for (let mask = 0; mask < 256; mask++) {
      const { state } = await compare(trial(mask, failure))
      assert.equal(!!state.error, failure === 'read' || failure === 'open')
    }
  }
  for (const size of [0, 1, 2, 5, 8, 15]) {
    for (const cores of [0, 1, 2, 3, 4, 8, 16]) {
      for (const reverse of [0, 1, 2]) {
        for (const fail of [-1, 0, 1, 2, 3, 4]) {
          const { state } = await compare(queue(size, cores, reverse, fail))
          assert(!state.error)
        }
      }
    }
  }
  for (const bad of [false, {}, [], 'depth', 0, ['level', 0]]) {
    const { state } = await protect(() => call('arb.reifyBundles', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-bundles', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
