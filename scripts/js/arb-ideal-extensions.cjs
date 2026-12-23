'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, write } = require('./arb-tree.cjs')
const native = require('../../workspaces/arb-ideal-extensions.cjs')
const Arborist = old('@npmcli/arborist')
const NpmExtension = old('@npmcli/arborist/lib/npm-extension.js')
const PackageExtensions = old('@npmcli/arborist/lib/package-extensions.js')

const root = { name: 'test', version: '1.0.0' }
const project = files => write(resolve('project-' + count++), {
  'package.json': JSON.stringify(root),
  'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
  ...files,
})
let count = 0
const source = `(pkg, ctx) => {
  ctx.log(pkg.name)
  return pkg.name === 'x' ? { dependencies: { extra: pkg.full ? '2' : '1' } } : {}
}`
const empty = project({})
const cjs = project({ '.npm-extension.cjs': 'exports.transformManifest = ' + source })
const esm = project({ '.npm-extension.mjs': 'export const transformManifest = ' + source })
const rules = { 'x@^1': { peerDependencies: { q: '*' } }, z: { dependencies: { a: '^2' } } }
const hashes = new Map([empty, cjs, esm].map(root => [root, new NpmExtension({ root }).hash]))
const packageHash = new PackageExtensions(rules).hash

const sample = (path, table, mask, options = {}) => async (api, effects) => {
  const before = files(path)
  const arb = new Arborist({ path, offline: true, ignoreExtension: !!(mask & 1), ...options })
  const disk = !!(mask & 2)
  const meta = {
    loadedFromDisk: disk, originalLockfileVersion: 3,
    npmExtensionHash: mask & 4 ? hashes.get(path) : 'prior module',
    packageExtensionsHash: mask & 8 ? packageHash : 'prior rules',
  }
  const inventory = new Set()
  const state = { depsQueue: [] }
  const expected = []
  const make = (name, fields = {}) => {
    const id = inventory.size
    const a = { id }, b = { id }
    const incoming = from => ({ get from () {
      effects.push(['from', id, from === a])
      expected.push(from)
      return from
    } })
    const n = {
      get package () {
        effects.push(['manifest', id])
        return { name, version: '1.0.0' }
      },
      get packageName () { effects.push(['name', id]); return name },
      get version () { effects.push(['version', id]); return '1.0.0' },
      set parent (value) {
        effects.push(['detach', id, value])
        assert.equal(value, null)
        assert.equal(inventory.delete(n), true)
      },
      edgesIn: [incoming(a), incoming(b), incoming(a)],
      ...fields,
    }
    inventory.add(n)
    return n
  }
  const nodes = [
    make('x', { isProjectRoot: true }), make('x', { isWorkspace: true }), make('x', { isTop: true }),
    make('x', { isLink: true }), make('x'), make('z'), make('other'),
    make('other', { npmExtensionApplied: {} }), make('other', { packageExtensionsApplied: {} }),
    make('other', { isLink: true, npmExtensionApplied: {} }),
  ]
  const ready = new Error('end of init')
  const done = new Error('end of extensions')
  const pass = new Set()
  const time = (event, key) => {
    if (event === 'end' && key === 'idealTree:init') {
      pass.add('init')
      arb.idealTree = { realpath: path, meta, inventory, target: { package: { packageExtensions: table } } }
      if (api === native) {
        throw ready
      }
    }
    if (event === 'start' && key === 'idealTree:userRequests') {
      assert.equal(api, Arborist)
      pass.add('loaded')
      throw done
    }
  }
  process.on('time', time)
  try {
    try {
      await arb.buildIdealTree()
      assert.fail('expected to stop before mutation')
    } catch (error) {
      if (error === ready) {
        await native.initialize(arb, state)
        pass.add('loaded')
      } else if (error !== done) {
        throw error
      }
    }
    assert(pass.has('loaded'))
    return [...inventory].map(n => nodes.indexOf(n))
  } finally {
    process.off('time', time)
    assert(pass.has('init'))
    if (api === native) {
      assert.equal(state.depsQueue.length, expected.length)
      expected.forEach((node, i) => assert.equal(state.depsQueue[i], node))
    }
    effects.push(['hashes', meta.npmExtensionHash, meta.packageExtensionsHash])
    assert.deepEqual(files(path), before)
  }
}

// Independently compose the two public reference layers on full manifests,
// observing both provenance records, the input, the cache and object identity.
const fresh = (path, table, ignoreExtension) => async api => {
  const tree = { realpath: path, meta: {}, target: { package: { packageExtensions: table } } }
  const state = {}
  const before = files(path)
  let apply
  if (api === native) {
    await api.initialize({ idealTree: tree, options: { ignoreExtension } }, state)
    apply = pkg => native.apply(state, pkg)
  } else {
    const npm = ignoreExtension ? undefined : new NpmExtension({ root: path })
    await npm?.load()
    const ext = new PackageExtensions(table)
    apply = raw => {
      const first = npm?.apply(raw)
      const base = first?.pkg || raw
      const second = ext.apply(base)
      return { pkg: second?.pkg || base, npmExtensionApplied: first?.applied,
        packageExtensionsApplied: second?.applied }
    }
  }
  try {
    const pkg = { name: 'x', version: '1.0.0', full: true }
    const first = apply(pkg)
    const result = structuredClone(first)
    if (first.pkg.dependencies) {
      first.pkg.dependencies.extra = 'edited'
    }
    return [result, first.pkg === pkg, apply(pkg), pkg, apply({ name: 'absent', version: '1' })]
  } finally {
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  for (const path of [empty, cjs, esm]) {
    for (const table of [rules, undefined]) {
      for (let mask = 0; mask < 16; mask++) {
        const result = await compare(sample(path, table, mask))
        assert(result.state.value)
      }
    }
    for (const table of [rules, undefined, {}, { x: { dependencies: { extra: '1' } } }]) {
      for (const ignore of [true, false]) {
        await compare(fresh(path, table, ignore))
      }
    }
  }
  for (const options of [{ extensionFile: 'missing.cjs' }, { extensionFile: 'bad.txt' }]) {
    await compare(sample(empty, rules, 2, options))
  }
  for (const content of ['exports.other = true',
    'exports.transformManifest = () => { throw new Error("invalid data") }']) {
    await compare(sample(project({ '.npm-extension.cjs': content }), rules, 2))
  }
  for (const invalid of [null, [], { 'a@': {} }, { z: { bin: 'x' } }]) {
    await compare(sample(cjs, invalid, 2))
  }
  for (const input of [false, [], {}, 'refresh', 1, ['layers']]) {
    const { state } = await protect(() => call('arb.idealExtensions', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-extensions', 'ideal-extensions', native, tests, Arborist)
  .catch(error => { console.error(error); process.exitCode = 1 })
