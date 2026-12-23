'use strict'

// Drive the same ordered edges through the public builder and the isolated
// manifest handler, recording the lock lookup and local manifest callback.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { files, write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const own = require('../../workspaces/arb-spec.cjs')
const native = require('../../workspaces/arb-ideal-manifest.cjs')
const original = old('@npmcli/arborist')
const ref = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))
const pacote = ref('pacote')
const npa = ref('npm-package-arg')
const root = { name: 'fixture', version: '1.0.0' }
const path = write(resolve('project'), {
  'package.json': JSON.stringify(root),
  'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
})
const inspect = spec => [spec.type, spec.name, spec.raw, spec.rawSpec, spec.fetchSpec, spec.saveSpec]
const options = opts => [opts.integrity, opts.avoid, opts.before, opts.fullMetadata, opts._isRoot, opts.offline]

const sample = (raw, mask) => async (api, effects) => {
  const before = files(path)
  const arb = new original({ path, offline: true, ignoreExtension: true })
  const ready = new Error('start resolution')
  const done = new Error('before placement')
  const failure = new Error('synthetic manifest')
  const edges = []
  const input = api === native ? own : npa
  const values = []
  const manifest = async (spec, opts) => {
    assert.notEqual(opts, arb.options)
    effects.push(['manifest', inspect(spec), options(opts)])
    const doc = { name: 'n', version: '1.0.0', index: values.length }
    values.push(doc)
    if (mask & 16 && values.length === 1) {
      throw failure
    }
    return doc
  }
  const clock = (event, key) => {
    if (event !== 'start' || key !== 'idealTree:#root') {
      return
    }
    const node = arb.idealTree.target
    arb.options.before = mask & 1 ? new Date('2022-02-01') : null
    arb.options.minReleaseAgeExclude = mask & 2 ? ['n', 'alias'] : []
    arb.options.allowFile = ['all', 'root', 'none', undefined][mask >> 6 & 3]
    if (mask & 8) {
      arb.auditReport = { get (name) { effects.push(['range', name]); return { range: '^3' } } }
    }
    const raws = [raw, raw, '^1.0.0', raw]
    for (const [i, spec] of raws.entries()) {
      const from = {
        package: root, realpath: path, path, children: new Map(), location: 'owner/' + i,
        isWorkspace: i === 1, isProjectRoot: i === 0,
      }
      edges.push({ spec, rawSpec: spec, type: 'prod', name: 'n', to: null, from })
    }
    Object.defineProperty(node, 'edgesOut', { value: edges })
    Object.defineProperty(arb.options, 'force', { enumerable: false, get () { throw done } })
    node.meta.checkYarnLock = (spec, opts) => {
      effects.push(['lock', inspect(spec), options(opts)])
      if (mask & 32) {
        throw failure
      }
      if (mask & 4) {
        opts.integrity = 'pinned'
        return input.resolve('n', '1.2.3', path)
      }
      return spec
    }
    if (api === native) {
      throw ready
    }
  }
  const oldManifest = pacote.manifest
  pacote.manifest = manifest
  process.on('time', clock)
  try {
    try {
      await arb.buildIdealTree()
      assert.fail('missing placement barrier')
    } catch (error) {
      if (error !== ready) {
        assert.equal(error, done)
      } else {
        const state = { manifest, manifests: new Map() }
        for (const edge of edges) {
          const spec = own.resolve(edge.name, edge.spec, path)
          const snapshot = new Map(state.manifests)
          try {
            const result = await api.fetch(arb, state, spec, edge)
            assert.equal(result, values.at(result.index))
            assert.equal(state.manifests.get(mask & 4 ? 'n@1.2.3' : spec.raw), result)
          } catch (e) {
            if (e !== failure) {
              assert.equal(e.code, 'EALLOWFILE')
              assert.equal(e.package, spec.toString())
            }
            assert.deepEqual(state.manifests, snapshot)
          }
        }
      }
    }
    return values.length
  } finally {
    process.off('time', clock)
    pacote.manifest = oldManifest
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  for (const raw of ['^1.2.0', 'npm:alias@1', 'file:./local.tgz', 'file:../local.tgz']) {
    for (let mask = 0; mask < 256; mask++) {
      const { state } = await compare(sample(raw, mask))
      assert(state.value)
    }
  }
  for (const arg of [1, true, {}, [], ['policy', 'other', 'all', false],
    ['policy', 'file', 'none', null], ['display', null], ['display', 1]]) {
    const { state } = await protect(() => call('arb.idealManifest', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-manifest', 'ideal-manifest', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
