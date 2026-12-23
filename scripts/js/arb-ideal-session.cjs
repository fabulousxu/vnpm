'use strict'

// Keep the actual Lean processes and frame reader. Observe channel identity,
// application errors, and completion of shutdown before a build settles.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { write, files, graph } = require('./arb-tree.cjs')
const calls = require('../../workspaces/calls.cjs')
const { scoped, call } = require('../../workspaces/bridge.cjs')
const opener = calls.open
const sessions = []
calls.open = (...args) => {
  const real = opener(...args)
  const session = { names: [], ended: false }
  sessions.push(session)
  return {
    call (method, data) {
      assert.equal(session.ended, false)
      session.names.push(method)
      return real.call(method, data)
    },
    async close () {
      assert.equal(session.ended, false)
      await real.close()
      session.ended = true
    },
  }
}
const current = require('../../workspaces/arborist')
calls.open = opener
const original = old('@npmcli/arborist')
const registry = 'https://registry.test/'
const manifest = (name, version, dependencies) => {
  const dist = { tarball: registry + name + '/-/' + name + '-' + version + '.tgz' }
  return { name, 'dist-tags': { latest: version },
    versions: { [version]: { name, version, dependencies, dist } } }
}
const project = (number, depth, missing) => {
  const version = '1.0.' + number
  const path = resolve('project-' + number)
  const packumentCache = new Map()
  const dependencies = i => i === depth ? {} : { ['dep' + i]: missing && i === depth - 1 ? '^2' : '^1' }
  for (let i = 0; i < depth; ++i) {
    const name = 'dep' + i
    packumentCache.set('full:' + registry + name, manifest(name, version, dependencies(i + 1)))
  }
  write(path, { 'package.json': JSON.stringify({ name: 'root', version, dependencies: dependencies(0) }) })
  return { path, registry, offline: true, ignoreScripts: true, packumentCache }
}
const build = async (Api, options) => {
  const previous = files(options.path)
  const arb = new Api(options)
  try {
    const tree = await arb.buildIdealTree()
    assert.equal(await arb.buildIdealTree(), tree)
    assert.equal(tree.inventory.size, options.packumentCache.size + 1)
    for (const node of tree.inventory.values()) {
      assert.equal(node.version, tree.version)
    }
    return graph(tree, Api)
  } finally {
    assert.deepEqual(files(options.path), previous)
    assert.equal(scoped.getStore(), undefined)
  }
}

const tests = async (compare, protect) => {
  let i = 0
  for (const depth of [0, 1, 2, 5]) {
    for (const missing of depth ? [false, true] : [false]) {
      for (const installStrategy of ['hoisted', 'nested', 'shallow', 'linked']) {
        const opts = { ...project(++i, depth, missing), installStrategy }
        sessions.length = 0
        const { state } = await compare(async (Api, effects) => {
          const local = structuredClone(opts)
          try {
            return await build(Api, local)
          } finally {
            effects.push([...local.packumentCache])
          }
        })
        if (missing) {
          assert.equal(state.error.properties[1][0][3][1], 'ETARGET')
        } else {
          assert(!state.error)
        }
        assert.equal(sessions.length, depth ? 1 : 0)
        if (depth) {
          const [{ ended, names }] = sessions
          assert(ended)
          // A failed speculative read of a transitive edge is retried
          // during placement. The root edge has no speculative read.
          const attempts = depth + Number(missing && depth > 1)
          for (const method of ['pack.pick', 'pack.document']) {
            assert.equal(names.filter(n => n === method).length, attempts, JSON.stringify(names))
          }
          for (const method of ['pack.registry', 'pack.merge']) {
            assert.equal(names.filter(n => n === method).length, depth - Number(missing))
          }
        }
      }
    }
  }
  for (const n of [2, 3, 5, 8]) {
    const projects = Array.from({ length: n }, (_, j) => project(++i, j + 1, false))
    sessions.length = 0
    const { state } = await protect(async Api => {
      await Promise.all(projects.map(opts => build(Api, opts)))
      assert.equal(sessions.length, n)
      assert(sessions.every(row => row.ended))
      return sessions
    })
    assert(!state.error)
  }
  const session = require('../../workspaces/arb-ideal-session.cjs')
  const { state } = await protect(() => session(async () => {
    await assert.rejects(call('arb.paths', false), { code: 'EAPIPROTOCOL' })
    assert.equal(await call('arb.paths', ['relative', '/project', '/project/pkg']), 'pkg')
  }))
  assert(!state.error)
  assert.equal(sessions.at(-1).ended, true)
  assert.deepEqual(sessions.at(-1).names, ['arb.paths', 'arb.paths'])
}

run('arb-ideal-session', 'arborist/index', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
