'use strict'

// test/arborist/build-ideal-tree.js ancient lockfile metadata.
// Keep the report, manifests, failures and all timer observations local.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { files, write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const native = require('../../workspaces/arb-ideal-inflate.cjs')
const original = old('@npmcli/arborist')
const pacote = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))('pacote')
const root = { name: 'project', version: '1.0.0' }
const path = write(resolve('project'), {
  'package.json': JSON.stringify(root),
  'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
})
const failed = new Error('offline fixture')
const invalid = new Error('package setter')

const sample = (mask, kind) => async (api, effects) => {
  const before = files(path)
  const arb = new original({ path, offline: true, ignoreExtension: true })
  const ready = new Error('initialized')
  const done = new Error('end of inflate')
  const jobs = []
  const meta = {
    type: mask & 32 ? 'npm-shrinkwrap.json' : 'package-lock.json',
    loadedFromDisk: !!(mask & 1), ancientLockfile: !!(mask & 2),
    hiddenLockfile: !!(mask & 4), originalLockfileVersion: [1, 2, 3, undefined][mask >> 3 & 3],
    packageExtensionsHash: null,
  }
  const tree = {
    isProjectRoot: true, package: {}, meta, edgesOut: new Map(),
    unsetDepFlags () { effects.push('unset') }, resetDepFlags () { effects.push('reset') },
  }
  tree.target = tree
  const inventory = new Set()
  tree.inventory = inventory
  const item = (name, version, resolved, location = 'node_modules/' + name) => {
    const entry = {
      name, version, resolved, location, path: resolve(path, location), integrity: 'local-' + name,
      resetDepFlags () { effects.push(['reset', name]) },
      set package (value) {
        effects.push(['pkg', name, value])
        if (name === 'setter') {
          throw invalid
        }
        jobs.push([name, value])
      },
    }
    inventory.add(entry)
  }
  if (kind !== 'empty') {
    inventory.add(tree)
    item('local', '1.2.0', 'file:../local', 'workspaces/local')
  }
  if (kind === 'packages') {
    item('a', '1.0.0', undefined)
    item('@s/b', '2.0.0', 'file:../../dep')
    item('setter', '1.0.0', 'https://example.invalid/package.tgz')
    item('missing', '', 'file:../local.tgz')
    item('p', '', null)
  }
  const clock = (event, key) => {
    if (key === 'idealTree:init' && event === 'end') {
      arb.idealTree = tree
      arb.options.lockfileVersion = [null, 1, 2, 3][mask >> 6 & 3]
      arb.options.before = new Date('2021-01-01')
      arb.options.minReleaseAgeExclude = ['a']
      for (const fn of ['addTracker', 'finishTracker']) {
        arb[fn] = key => {
          if (key.startsWith('idealTree:inflate')) {
            effects.push([fn, key])
          }
        }
      }
      if (api === native) {
        throw ready
      }
    }
    if (key === 'idealTree:inflate') {
      effects.push(['time', event, key])
    } else if (key === 'idealTree:userRequests' && event === 'start') {
      throw done
    }
  }
  const manifest = async (spec, options) => {
    const { name, raw, rawSpec, type, fetchSpec, where } = spec
    effects.push(['request', name, raw, rawSpec, type, fetchSpec, where, options.resolved,
      options.integrity, options.fullMetadata, options.before, options === arb.options])
    if (name === 'missing') {
      throw failed
    }
    if (name === 'a') {
      await new Promise(resolve => setImmediate(resolve))
    }
    return { name, version: '3.0.0', _id: 'old' }
  }
  const saved = pacote.manifest
  pacote.manifest = manifest
  process.on('time', clock)
  try {
    try {
      await arb.buildIdealTree()
      assert.fail('no user request barrier')
    } catch (error) {
      if (error === ready) {
        await api(arb, { manifest })
      } else {
        assert.equal(error, done)
      }
    }
    return [meta.originalLockfileVersion, jobs]
  } finally {
    process.off('time', clock)
    pacote.manifest = saved
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  for (const kind of ['empty', 'root', 'packages']) {
    for (let mask = 0; mask < 256; mask++) {
      const { state } = await compare(sample(mask, kind))
      assert(state.value)
    }
  }
  for (const arg of [true, 1, {}, [], ['heading', 0], ['notice', true], ['failure', 'n'], ['task', null]]) {
    const { state } = await protect(() => call('arb.idealInflate', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-inflate', 'ideal-inflate', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
