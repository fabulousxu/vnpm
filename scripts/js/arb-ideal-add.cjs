'use strict'

// test/arborist/build-ideal-tree.js: adding a tarball, adding a symlink
// to a symlink and resolving tags. Stop at the package refresh barrier.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, write } = require('./arb-tree.cjs')
const native = require('../../workspaces/arb-ideal-add.cjs')
const original = old('@npmcli/arborist')
const pacote = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))('pacote')
const resolved = Symbol.for('resolvedAdd')
const root = { name: 'fixture', version: '1.0.0' }
const dir = write(resolve('base'), {
  local: {}, symlink: ['link'], link: ['local'], 'p.tgz': 'synthetic', project: {
    'package.json': JSON.stringify(root),
    'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
  },
})
const path = resolve(dir, 'project')
const view = (s, tree) => [s.type, s.name, s.raw, s.rawSpec, s.fetchSpec, s.saveSpec,
  s.where, s.scope, s.escapedName, s.registry, s.tree === tree, String(s)]

const scenario = (args, mask) => async (api, effects) => {
  const before = files(dir)
  const options = { add: [...args], saveBundle: !!(mask & 8) }
  options.saveType = [undefined, 'prod', 'dev', 'peer', 'peerOptional', 'optional'][mask % 6]
  const arb = new original({
    path, offline: true, ignoreExtension: true,
    before: mask & 1 ? new Date('2023-01-01') : null,
    minReleaseAgeExclude: mask & 2 ? ['@s/*', 'r'] : ['n'],
  })
  const ready = new Error('before add')
  const done = new Error('refresh')
  const pkg = { name: 'project', dependencies: { a: '^4' }, devDependencies: { q: '^2' } }
  const tree = {
    target: { path }, isWorkspace: !!(mask & 4), isProjectRoot: !!(mask & 8),
    get package () { return pkg },
    set package (obj) { assert.equal(obj, pkg); throw done },
  }
  const clock = (event, key) => {
    if (event === 'start' && key === 'idealTree:userRequests') {
      arb.idealTree = { target: tree }
      if (api === native) {
        throw ready
      }
    }
  }
  const originalFetch = pacote.manifest
  const manifest = async (spec, opts) => {
    effects.push(['manifest', view(spec, tree), opts._isRoot, opts.before, opts.offline,
      opts === arb.options, arb[resolved].map(s => s.name)])
    if (spec.name === 'skip') {
      throw Object.assign(new Error('no release'), { code: 'ETARGET' })
    }
    if (spec.name === 'slow') {
      await new Promise(resolve => setImmediate(resolve))
    }
    return { name: spec.name === 'redirect' ? 'new' : spec.name || spec.type, version: '2.3.4' }
  }
  pacote.manifest = manifest
  process.on('time', clock)
  try {
    try {
      await arb.buildIdealTree(options)
      assert.fail('missing refresh')
    } catch (error) {
      if (error === ready) {
        await api.add(arb, { manifest }, tree, options)
      } else if (error !== done) {
        throw error
      }
    }
    return pkg
  } finally {
    process.off('time', clock)
    pacote.manifest = originalFetch
    effects.push(['resolved', arb[resolved].map(s => view(s, tree)), pkg])
    assert.deepEqual(files(dir), before)
  }
}

const tests = async (compare, protect) => {
  const additions = [['a'], ['a@latest', 'q@2'], ['a@*', 'q@^2', 'x@npm:q@1'], ['@s/a@next'],
    ['slow@rc', 'a', '@s/b@beta', 'q@1'], ['redirect@alpha', 'r@beta'], ['q@file:base/p.tgz'],
    ['./base/p.tgz', 'r'], ['./base/symlink'], ['a@file:base/symlink', 'r@beta'],
    ['q@file:base/absent'], ['file:base/local', 'q@2', 'r@beta'], ['a@1', 'a@2', 'a@*']]
  for (let mask = 0; mask < 24; mask++) {
    for (const specs of additions) {
      const { state } = await compare(scenario(specs, mask))
      assert(state.value)
    }
    for (const specs of [['a', 'skip@beta'], ['q', 'bad name@1'], ['q', null]]) {
      const { state } = await compare(scenario(specs, mask))
      assert(state.error)
    }
  }
  for (const input of [false, 0, {}, 'pin', [], ['pin', 1, 'x'], ['local', null]]) {
    const { state } = await protect(() => call('arb.idealAdd', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-add', 'ideal-add', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
