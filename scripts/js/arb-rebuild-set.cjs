'use strict'

// Inspect the completed build set by observing the target.package reads
// between queue construction and the end of build:queue. No command or
// link operation is reached.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { files, write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { collect } = require('../../workspaces/arb-rebuild-set.cjs')
const { create } = require('../../workspaces/arb-rebuild-scope.cjs')
const original = old('@npmcli/arborist/lib/arborist/rebuild.js')(class {})
const removed = Symbol.for('trashList')
const check = Symbol.for('checkBins')
const paths = Symbol.for('bundledPayloadPaths')
const script = { install: 'printf fixture' }

const scenario = (dir, mask, group, fail) => async (Api, effects) => {
  const before = files(dir)
  const observed = []
  let reading = false
  const all = []
  const checked = []
  const root = {
    meta: { loadedFromDisk: !!(mask & 1), originalLockfileVersion: mask & 2 ? 3 : 1 },
  }
  const item = (name, depth, pkg, extra) => {
    const node = {
      path: resolve(dir, name), name, depth, root, children: new Map(), isWorkspace: true,
      get package () {
        if (reading) {
          observed.push(name)
        }
        return pkg
      },
      ...extra,
    }
    node.target ??= node
    all.push(node)
    return node
  }
  const pkg = {}
  if (mask & 4) {
    pkg.gypfile = false
  }
  if (mask & 8) {
    pkg.bin = { cmd: 'cli' }
  }
  if (mask & 16) {
    pkg.scripts = { postinstall: 'printf local' }
  }
  const subject = item('pkg', 2, pkg, { hasInstallScript: !!(mask & 32) })
  const nodes = [subject]
  if (group) {
    const store = item('s', 1, { gypfile: false }, { isStoreLink: true, isLink: true, target: subject })
    const leaf = item('alpha', 3, { scripts: { ...script } }, { inBundle: true })
    const child = item('Z', 3, { scripts: { ...script } }, { inBundle: true })
    const outside = item('outside', 1, { scripts: { ...script } })
    subject.children.set('z', child).set('o', outside).set('a', leaf)
    child.children.set('a', leaf)
    leaf.children.set('z', child)
    pkg.bundleDependencies = ['z', 'a']
    nodes.push(leaf, store)
  }
  const arb = Api === original ? new Api() : {}
  let reads = 0
  arb.options = {
    ignoreScripts: true, binLinks: true, rebuildBundle: !(mask & 64),
    get strictAllowScripts () { reading = ++reads === 2; return false },
  }
  arb[removed] = new Set(mask & 128 ? [subject.path] : [])
  arb[paths] = new Set()
  arb[check] = async node => {
    checked.push(node.name)
    if (fail) {
      throw new Error('bin ' + node.name)
    }
  }
  const done = new Error('queue complete')
  const stop = (op, key) => {
    if (op === 'end' && key === 'build:queue') {
      throw done
    }
  }
  try {
    if (Api === original) {
      process.on('time', stop)
      try {
        await arb.rebuild({ nodes })
        assert.fail('did not stop at queue')
      } catch (error) {
        if (error !== done) {
          throw error
        }
      }
    } else {
      const result = await Api(arb, create(), nodes)
      observed.push(...result.map(node => node.target.name))
      assert.equal(new Set(result).size, result.length)
    }
  } finally {
    reading = false
    process.off('time', stop)
    effects.push(checked, observed, all.map(node => [node.name, node.package,
      node.package.scripts === node.target.package.scripts]))
    assert.deepEqual(files(dir), before)
  }
  return observed
}

const tests = async (compare, protect) => {
  const json = JSON.stringify({ name: 'pkg', scripts: { ...script, missing: 0 } })
  let seq = 0
  for (const contents of [{}, { 'package.json': json }, { 'package.json': 'bad', 'binding.gyp': '{}' },
    { 'binding.gyp': '{}', 'package.json': json }, { 'binding.gyp': {}, 'package.json': 'null' }]) {
    const dir = write(resolve('set-' + ++seq), { pkg: contents })
    for (let mask = 0; mask < 256; mask++) {
      const { state } = await compare(scenario(dir, mask))
      assert(!state.error)
    }
    // Avoid racing independent bin checks here. Their error ordering
    // is covered with explicit resolvers in tap-arb-rebuild-set.
    for (const mask of [16, 20, 80, 144, 208]) {
      const { state } = await compare(scenario(dir, mask, true))
      assert(!state.error)
    }
    const { state } = await compare(scenario(dir, 8, false, true))
    assert.equal(state.error.message, 'bin pkg')
  }
  for (const invalid of [true, 0, '', {}, ['refresh'], []]) {
    const { state } = await protect(() => call('arb.rebuildSet', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-rebuild-set', 'arborist/rebuild', collect, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
