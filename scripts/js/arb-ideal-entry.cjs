'use strict'

// Exercise the public method without replacing a builder phase or any
// pacote methods. Provide only local packages and caller-owned documents.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { files, graph, write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
// The two real, independent reads can finish in either order. Hold only
// delivery of the second result until the first has had its turn. No
// contents or errors are supplied by this test wrapper.
const fs = require('node:fs/promises')
const readFile = fs.readFile
let gate
fs.readFile = (...args) => {
  const pending = readFile(...args)
  const schedule = gate
  const index = schedule?.paths.indexOf(args[0])
  if (!(index >= 0)) {
    return pending
  }
  return pending.then(async contents => {
    if (index === 0) {
      setImmediate(schedule.release)
    } else {
      await schedule.wait
    }
    schedule.seen.push(args[0])
    return contents
  })
}
const current = require('../../workspaces/arborist')
assert.equal(current, require('../../workspaces/arborist/lib/index.js'))
const original = old('@npmcli/arborist')
const registry = 'https://registry.test/'
const json = JSON.stringify
const project = { name: 'project', version: '1.0.0' }
const local = { name: 'local', version: '1.0.0', bin: 'cli' }
const child = { name: 'a', version: '1.2.0' }
const core = { ...project, dependencies: { a: '^1' } }
let seq = 0
const fixture = (pkg, extra = {}) => write(resolve('project-' + ++seq), {
  'package.json': typeof pkg === 'string' ? pkg : json(pkg), ...extra,
})

const documents = () => {
  const cache = new Map()
  const add = (name, rows) => {
    const versions = Object.fromEntries(rows.map(([version, extra]) => [version, {
      name, version, ...extra, dist: { tarball: registry + name + '/-/' + name + '-' + version + '.tgz' },
    }]))
    const doc = { name, versions, 'dist-tags': rows.length ? { latest: rows.at(-1)[0] } : {} }
    for (const level of ['full', 'corgi']) {
      cache.set(level + ':' + registry + name, structuredClone(doc))
    }
  }
  add('a', [['1.2.0', {}], ['1.3.0', {}], ['2.0.0', {}]])
  add('b', [['1.0.0', { dependencies: { a: '^1' } }]])
  add('p', [['1.0.0', { peerDependencies: { a: '^1' } }]])
  add('q', [['1.0.0', { peerDependencies: { a: '^2' } }]])
  add('missing', [])
  return cache
}

const requested = arb => [...arb.explicitRequests].map(edge =>
  [edge.name, edge.spec, edge.rawSpec, edge.type, edge.from?.location, edge.to?.location, edge.action])

const trial = (path, opts, input, fail) => async (Api, effects) => {
  const before = files(path)
  const packumentCache = documents()
  const config = { path, offline: true, registry, packumentCache,
    ignoreScripts: true, ignoreExtension: true, ...structuredClone(opts) }
  const arb = new Api(config)
  const time = (...row) => {
    effects.push(['time', ...row])
    if (row[0] === 'start' && row[1] === fail) {
      throw new Error('stop at ' + fail)
    }
  }
  const progress = (...row) => effects.push(['progress', ...row])
  const changes = structuredClone(input)
  process.on('time', time)
  process.on('progress', progress)
  try {
    const promise = arb.buildIdealTree(changes)
    assert(promise instanceof Promise)
    const tree = await promise
    assert.equal(tree, arb.idealTree)
    const size = effects.length
    const invalid = Object.defineProperty({}, 'add', { enumerable: true, get () { assert.fail('cached options') } })
    assert.equal(await arb.buildIdealTree(invalid), tree)
    assert.equal(effects.length, size)
    const requests = requested(arb)
    const copy = arb.explicitRequests
    copy.clear()
    assert.deepEqual(requested(arb), requests)
    return [graph(tree, Api), requests, arb[Symbol.for('resolvedAdd')].map(s =>
      [s.name, s.raw, s.type, s.rawSpec, s.fetchSpec]), changes]
  } finally {
    process.off('time', time)
    process.off('progress', progress)
    effects.push(['after', !!arb.idealTree, !!arb.actualTree, !!arb.virtualTree,
      arb[Symbol.for('flagsSuspect')], arb[Symbol.for('updateAll')], arb[Symbol.for('updateNames')]])
    effects.push([...packumentCache])
    assert.deepEqual(files(path), before)
  }
}

const ordered = (disk, first, opts, change) => async (Api, effects) => {
  const order = first === 'a' ? ['a', 'extra'] : ['extra', 'a']
  const paths = order.map(name => resolve(disk, 'node_modules', name, 'package.json'))
  const ready = Promise.withResolvers()
  gate = { paths, wait: ready.promise, release: ready.resolve, seen: [] }
  try {
    return await trial(disk, opts, change)(Api, effects)
  } finally {
    const { seen } = gate
    gate = undefined
    assert.deepEqual(seen, paths)
    effects.push(['delivered', seen])
  }
}

const tests = async (compare, protect) => {
  const empty = fixture(project)
  const disk = fixture(core, { node_modules: {
    a: { 'package.json': json(child) }, extra: { 'package.json': json({ name: 'extra', version: '1.0.0' }) },
  } })
  const lock = fixture(core, { 'package-lock.json': json({ ...project, lockfileVersion: 3, packages: {
    '': core, 'node_modules/a': { ...child },
  } }) })
  const link = fixture({ ...project, dependencies: { local: 'file:./local' } },
    { local: { 'package.json': json(local) } })
  const ws = fixture({ ...project, workspaces: ['ws/*'] },
    { ws: { local: { 'package.json': json(local) } } })
  for (const path of [empty, disk, lock, link, ws]) {
    for (let mask = 0; mask < 32; mask++) {
      const opts = { follow: !!(mask & 1), packageLock: !!(mask & 2), installLinks: !!(mask & 4),
        legacyPeerDeps: !!(mask & 8), prune: !!(mask & 16) }
      const out = await compare(path === disk ? ordered(disk, 'a', opts) : trial(path, opts))
      if (path === disk) {
        const reverse = await compare(ordered(disk, 'extra', opts))
        assert.ok(reverse.state.value)
        assert(reverse.effects.some(([key, event, label]) =>
          key === 'time' && event === 'end' && label === 'idealTree'))
      }
      assert.ok(out.state.value)
      assert(out.effects.some(([key, event, label]) =>
        key === 'time' && event === 'end' && label === 'idealTree'))
    }
  }
  for (const path of [empty, disk, lock]) {
    for (const opts of [{}, { installStrategy: 'nested' }, { installStrategy: 'shallow', preferDedupe: true }]) {
      for (const change of [{ add: ['a'] }, { add: ['b@1'] }, { add: ['alias@npm:a@1'] },
        { update: true }, { update: ['a'] }, { rm: ['a'] }]) {
        const load = path === disk && change.update !== true
        const out = await compare(load ? ordered(disk, 'a', opts, change) : trial(path, opts, change))
        if (load) {
          assert.ok((await compare(ordered(disk, 'extra', opts, change))).state.value)
        }
        assert.ok(out.state.value)
      }
    }
  }
  for (const dependencies of [{ b: '1' }, { a: '1', p: '1' }, { p: '1', q: '1' }]) {
    const path = fixture({ ...project, dependencies })
    for (const legacyPeerDeps of [true, false]) {
      for (const strictPeerDeps of [true, false]) {
        const out = await compare(trial(path, { legacyPeerDeps, strictPeerDeps }))
        assert.equal(!!out.state.error, !!dependencies.q && !legacyPeerDeps)
      }
    }
  }
  const added = await compare(trial(empty, {}, { add: ['file:' + resolve(link, 'local')] }))
  assert.ok(added.state.value)
  for (const [path, opts, changes] of [
    [link, {}, { add: ['file:./local'] }],
    [empty, { global: true }], [empty, {}, { rm: ['a@1'] }], [empty, {}, { update: ['bad@2'] }],
    [fixture('{'), {}], [link, { allowDirectory: 'none' }],
    [fixture({ ...project, engines: { node: '0' } }), { engineStrict: true }],
    [fixture({ ...project, dependencies: { a: '^3' } }), {}],
  ]) {
    assert.ok((await compare(trial(path, opts, changes))).state.error)
  }
  for (const label of ['idealTree:init', 'idealTree:userRequests', 'idealTree:buildDeps',
    'idealTree:#root', 'idealTree:fixDepFlags']) {
    const out = await compare(trial(empty, {}, {}, label))
    assert.equal(out.state.error.message, 'stop at ' + label)
    assert(out.effects.some(row => row[0] === 'time' && row[1] === 'end' && row[2] === 'idealTree'))
  }
  await compare(async Api => {
    const idealTree = { test: 'cached' }
    const arb = new Api({ path: empty, idealTree })
    assert.equal(await arb.buildIdealTree({ update: ['invalid@1'] }), idealTree)
    return [arb.buildIdealTree.name, arb.buildIdealTree.length, arb.buildIdealTree.constructor.name]
  })
  for (const raw of [null, 0, 'true', [], [true], {}]) {
    const out = await protect(() => call('arb.idealEntry', raw))
    assert.equal(out.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-entry', 'ideal-entry', current, tests, original).finally(() => { fs.readFile = readFile })
