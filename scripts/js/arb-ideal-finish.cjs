'use strict'

const assert = require('node:assert/strict')
const { resolve, join } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, write } = require('./arb-tree.cjs')
const finish = require('../../workspaces/arb-ideal-finish.cjs')
const PackageExtensions = require('../../workspaces/arborist/lib/package-extensions.js')
const Arborist = old('@npmcli/arborist')

const projects = [undefined, {}, { 'a@^1': { dependencies: { c: '*' } } }].map((rules, i) => {
  const root = { name: 'test', version: '1.0.0', packageExtensions: rules }
  const path = write(resolve('fixture-' + i), {
    'package.json': JSON.stringify(root),
    'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
    'one': { '.npm-extension.mjs': 'throw new Error("do not load")' },
    'two': { '.npm-extension.cjs': 'throw new Error("do not load")' },
    'other': {},
    'a.patch': 'synthetic content',
  })
  return { path, packageExtensions: new PackageExtensions(rules) }
})

const sample = ({ path, packageExtensions }, mask, patch = {}) => async (api, effects) => {
  const before = files(path)
  const arb = new Arborist({ path, offline: true, ignoreExtension: true,
    allowUnusedPatches: patch.allow })
  const pkg = { name: 'a', version: mask & 1 ? '2.0.0' : '1.0.0',
    packageExtensions: mask & 2 ? null : undefined, patchedDependencies: patch.member,
    os: patch.os }
  const make = (name, pkg, flags) => ({
    name, version: pkg.version, package: pkg, shouldOmit: () => false, edgesIn: new Set(),
    ...flags,
  })
  const ws = make('a', pkg, { isWorkspace: true, isProjectRoot: !!(mask & 8),
    realpath: join(path, mask & 4 ? 'one' : 'other') })
  const link = make('a', pkg, { isWorkspace: true, isLink: true, realpath: join(path, 'one') })
  const second = make('b', { version: '1.0.0' }, { isWorkspace: true,
    realpath: join(path, mask & 16 ? 'two' : 'other') })
  const plain = make('child', { version: '3.0.0' }, { patched: { path: 'old' } })
  const nodes = [plain, link, ws, second]
  const tree = {
    path, package: { patchedDependencies: patch.root },
    inventory: { values () { effects.push(['visit']); return nodes.values() } },
  }
  const options = { rm: patch.rm }
  const ready = new Error('ready')
  let reached = 0
  const time = (action, name) => {
    if (action === 'end' && name === 'idealTree:fixDepFlags') {
      reached++
      arb.idealTree = tree
      if (api === finish) {
        throw ready
      }
    }
  }
  process.on('time', time)
  try {
    try {
      assert.equal(await arb.buildIdealTree(options), tree)
      assert.equal(api, Arborist)
    } catch (error) {
      if (error !== ready) {
        throw error
      }
      await finish(arb, { packageExtensions }, options)
    }
    return [plain.patched, plain.patchRemoved, tree.package.patchedDependencies]
  } finally {
    process.off('time', time)
    assert.equal(reached, 1)
    assert.deepEqual(files(path), before)
    effects.push(['after', plain.patched, plain.patchRemoved, tree.package.patchedDependencies])
  }
}

const tests = async (compare, protect) => {
  for (const project of projects) {
    for (let mask = 0; mask < 32; mask++) {
      const result = await compare(sample(project, mask))
      assert(result.state.value)
    }
    for (const patch of [
      { root: { child: 'a.patch' } }, { root: { child: 'absent' } },
      { member: { a: 'a.patch' } }, { root: { unknown: 'unused' } },
      { root: { unknown: 'unused' }, allow: true }, { root: { unknown: 'unused' }, rm: ['unknown'] },
      { os: 'incompatible', member: { a: 'a.patch' } },
    ]) {
      await compare(sample(project, 22, patch))
    }
  }
  for (const input of [false, [], {}, ['member'], ['package', null], ['module', true],
    ['selector', 'a'], ['selector', 'p', {}], ['member', 'a']]) {
    const { state } = await protect(() => call('arb.idealFinish', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-finish', 'ideal-finish', finish, tests, Arborist)
  .catch(error => { console.error(error); process.exitCode = 1 })
