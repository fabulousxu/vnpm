'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { files, graph, write } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const candidate = require('../../workspaces/arborist/lib/index.js')
const original = old('@npmcli/arborist')
const suspect = Symbol.for('flagsSuspect')
const json = JSON.stringify

const load = (path, supplied, pkg, options = {}) => async (Api, effects) => {
  const before = files(path)
  const arb = new Api({ path, ...options })
  const root = supplied ? new Api.Node({ path, pkg: structuredClone(pkg), dev: true, optional: false,
    devOptional: true, peer: false, meta: supplied === 2 ? await Api.Shrinkwrap.load({ path }) : null }) : undefined
  try {
    const promise = arb.loadVirtual({ root })
    assert(promise instanceof Promise)
    const tree = await promise
    assert.equal(arb.virtualTree, tree)
    if (root) {
      assert.equal(tree, root)
    }
    assert.equal(await arb.loadVirtual({ root: { get meta () { throw new Error('must reuse') } } }), tree)
    return graph(tree, Api)
  } finally {
    effects.push([arb[suspect], !!arb.virtualTree, root && arb.virtualTree === root])
    if (arb.virtualTree) {
      effects.push([...arb.virtualTree.inventory.keys()])
      assert.equal(await arb.loadVirtual(), arb.virtualTree)
    }
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  let next = 0
  const dir = (pkg, lock, others) => write(resolve('case-' + ++next), {
    ...(pkg === undefined ? {} : { 'package.json': typeof pkg === 'string' ? pkg : json(pkg) }),
    ...(lock === undefined ? {} : { 'package-lock.json': typeof lock === 'string' ? lock : json(lock) }),
    ...others,
  })
  for (let mask = 0; mask < 32; mask++) {
    const field = ['dependencies', 'devDependencies', 'optionalDependencies', 'peerDependencies'][mask % 4]
    const pkg = { name: 'project', version: '1.0.0', [field]: { x: '*' }, dependencies: {
      ...(field === 'dependencies' && { x: '*' }), a: 'file:lib' } }
    const flags = { dev: !!(mask & 1), optional: !!(mask & 2), peer: !!(mask & 4),
      devOptional: !!(mask & 8), extraneous: !!(mask & 16) }
    const child = { name: 'a', version: '1.2.0', dependencies: { y: '2' } }
    const lock = { lockfileVersion: mask % 2 ? 2 : 3, packages: {
      '': pkg, 'node_modules/a': { link: true, resolved: 'lib' },
      'node_modules/x': { version: '1.0.0', ...flags },
      'node_modules/y': { version: '2.0.0', ...flags }, lib: { ...child, ...flags },
      'node_modules/extra': { version: '0.1.0', ...flags },
    } }
    const actual = mask & 4 ? { ...pkg, devDependencies: { x: '1.2.0' } } : pkg
    const path = dir(actual, lock,
      { lib: { 'package.json': mask & 16 ? '{' : json({ ...child, version: '1.3.0' }) } })
    for (const mode of [0, 1, 2]) {
      const result = await compare(load(path, mode, actual, { legacyPeerDeps: !!(mask & 8) }))
      assert(result.state.value)
    }
  }
  const pkg = { name: 'root', dependencies: { x: '^1' } }
  const oldLock = { name: 'root', lockfileVersion: 1, dependencies: {
    x: { version: '1.2.3', requires: { y: '1' }, dependencies: { y: { version: '1.0.0', bundled: true } } },
  } }
  for (const lock of [undefined, '{', null, {}, oldLock,
    { lockfileVersion: 3, packages: {} }, { lockfileVersion: 3, packages: { '': pkg } },
    { lockfileVersion: 4, packages: { '': pkg, 'node_modules/x': { version: '1.1.0', patched: 'patched' } } }]) {
    for (const manifest of [undefined, pkg, '{']) {
      const path = dir(manifest, lock)
      for (const mode of [0, 1, 2]) {
        await compare(load(path, mode, pkg))
      }
    }
  }
  for (const target of ['.', 'local', 'missing', 'node_modules/y', 'node_modules/z', 'node_modules/x']) {
    const lock = { lockfileVersion: 3, packages: {
      '': pkg, 'node_modules/x': { link: true, resolved: target },
      'node_modules/y': { link: true, resolved: 'local' },
      'node_modules/z': { name: 'z', version: '1.0.0' },
      local: { name: 'x', version: '1.1.0' },
    } }
    const path = dir(pkg, lock)
    for (const mode of [0, 1, 2]) {
      const result = await compare(load(path, mode, pkg))
      if (['missing', 'node_modules/x', 'node_modules/y'].includes(target)) {
        assert.match(result.state.error.message, /^Missing target in lock file:/)
      }
    }
  }
  for (const patterns of [['mods/*'], ['mods/a', 'mods/*'], ['mods/*', '!mods/b'], { packages: ['mods/*'] }]) {
    const root = { name: 'root', workspaces: patterns }
    const lock = { lockfileVersion: 3, packages: {
      '': root, 'mods/a': { name: '@scope/a', version: '1.0.0' }, 'mods/b': { name: 'b', version: '1.0.0' },
      'node_modules/@scope/a': { link: true, resolved: 'mods/a' },
      'node_modules/b': { link: true, resolved: 'mods/b' },
    } }
    for (const name of ['b', 'renamed', '@scope/a']) {
      const path = dir(root, lock, { mods: {
        a: { 'package.json': json({ name: '@scope/a', version: '1.0.0' }) },
        b: { 'package.json': json({ name, version: '1.1.0' }) },
      } })
      for (const mode of [0, 1, 2]) {
        const result = await compare(load(path, mode, root))
        if (!mode && name === 'b') {
          assert(result.state.value)
        }
      }
    }
  }
  const conflict = { ...pkg, overrides: { x: '2' } }
  for (const mode of [0, 1, 2]) {
    const path = dir(conflict, { lockfileVersion: 3, packages: { '': pkg } })
    await compare(load(path, mode, conflict))
  }
  for (const input of [0, false, {}, [], ['open'], ['open', 1, false], ['open', false, 1],
    ['link', 'x', null, false], ['link', 'x', '', 0], ['link', 'x', '']]) {
    const { state } = await protect(() => call('arb.virtual', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-virtual', 'virtual', candidate, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
