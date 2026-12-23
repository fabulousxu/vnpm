'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const changed = require('../../workspaces/arb-virtual-edges.cjs')
const Loader = old('@npmcli/arborist/lib/arborist/load-virtual.js')(class {})
const suspect = Symbol.for('flagsSuspect')
const path = process.cwd()
const original = async root => {
  const arb = new Loader()
  arb.path = path
  arb[suspect] = false
  assert.equal(await arb.loadVirtual({ root }), root)
  return arb[suspect]
}
const current = async root => changed(root.meta, root, path)
const spec = i => [undefined, null, 0, '0', '*', '1', 'file:x'][i % 7]
const fields = ['devDependencies', 'optionalDependencies', 'dependencies', 'peerDependencies']
const types = ['dev', 'optional', 'prod', 'peer', 'peerOptional', 'workspace']

const scenario = (pkg, entries, mode) => async (check, effects) => {
  const lock = structuredClone(pkg)
  const edgesOut = new Map(entries.map(([name, type, value]) => [name, {
    get type () { effects.push(['type', name]); return type },
    get spec () { effects.push(['spec', name]); return value },
  }]))
  const read = edgesOut.get.bind(edgesOut)
  edgesOut.get = name => { effects.push(['get', name]); return read(name) }
  const meta = {
    data: { packages: { '': lock } }, originalLockfileVersion: 3,
    get loadedFromDisk () { effects.push('disk'); return mode !== 'memory' },
    get ancientLockfile () { effects.push('ancient'); return mode === 'ancient' },
    get (key) { effects.push(['lock', key]); return this.data.packages[key] },
  }
  const root = { path, isRoot: true, unsetDepFlags () {}, edgesOut, meta }
  try {
    return await check(root)
  } finally {
    effects.push(lock)
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 64; mask++) {
    for (let y = 0; y < 8; y++) {
      for (let x = 0; x < 8; x++) {
        const pkg = {}
        for (const [i, key] of fields.entries()) {
          if (mask & (1 << i)) {
            pkg[key] = { x: spec(mask + y), ...(y < 4 ? { y: 'y' } : {}) }
          }
        }
        if (mask & 16) {
          pkg.peerDependenciesMeta = { x: { optional: mask & 32 }, y: { optional: y < 2 }, z: { optional: true } }
        }
        const entries = []
        if (x !== 7) {
          entries.push(['x', types[x % 6], spec(mask + y + (x === 6 ? 1 : 0))])
        }
        if (y < 6) {
          entries.push(['y', types[y], 'y'])
        }
        if (y === 6) {
          entries.push(['extra', 'prod', '*'])
        }
        await compare(scenario(pkg, entries))
      }
    }
  }
  const conflicting = { dependencies: { x: '1' }, optionalDependencies: { x: '2' },
    peerDependencies: { y: '*' }, peerDependenciesMeta: { y: { optional: true } } }
  for (const mode of ['memory', 'ancient', 'modern']) {
    for (const workspaces of [undefined, {}, 'invalid', [], ['w/*']]) {
      await compare(scenario({ ...conflicting, workspaces }, [
        ['x', 'optional', '2'], ['y', 'peerOptional', '*'],
      ], mode))
    }
    await compare(scenario({ peerDependenciesMeta: { x: null } }, [], mode))
  }
  for (const input of [[], {}, true, 0, '', ['inspect']]) {
    const { state } = await protect(() => call('arb.virtualEdges', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-virtual-edges', 'virtual-edges', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
