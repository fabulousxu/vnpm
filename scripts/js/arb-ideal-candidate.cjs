'use strict'

// test/arborist/build-ideal-tree.js workspace precedence, installLinks,
// missing versions, and failure nodes. Only in-memory synthetic manifests.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { files, write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { resolve: specFor } = require('../../workspaces/arb-spec.cjs')
const native = require('../../workspaces/arb-ideal-candidate.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist/lib/index.js')
const pacote = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))('pacote')
const root = { name: 'project', version: '1.0.0' }
const local = { 'package.json': JSON.stringify({ name: 'x', version: '2.0.0', dependencies: { z: '*' } }) }
const base = write(resolve('fixture'), {
  outside: local, project: {
    'package.json': JSON.stringify(root),
    'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
    local, broken: { 'package.json': '{' },
  },
})
const path = resolve(base, 'project')

const sample = (raw, mask) => async (api, effects) => {
  const before = files(base)
  const Api = api === original ? original : current
  const arb = new original({ path, offline: true, ignoreExtension: true, installLinks: !!(mask & 1) })
  const ready = new Error('start')
  const done = new Error('before placement')
  const denied = Object.assign(new Error('fixture missing'), { code: 'ENOENT' })
  const owner = new Api.Node({ path, pkg: root })
  const edge = { name: 'x', from: owner, spec: raw, rawSpec: raw, type: 'prod', to: null }
  const member = new Api.Node({ name: 'x', path: resolve(path, 'local'), pkg: { name: 'x', version: '4.0.0' } })
  Object.defineProperty(member, 'isWorkspace', { value: true })
  member.satisfies = e => {
    assert.equal(e, edge)
    effects.push('workspace')
    return !!(mask & 4)
  }
  const manifest = async (spec, options) => {
    effects.push(['manifest', spec.raw, spec.type, spec.fetchSpec, options.fullMetadata, options._isRoot])
    if (mask & 8) {
      throw denied
    }
    return { name: 'x', ...((mask & 16) ? {} : { version: '1.0.0' }), dependencies: { n: '^1' } }
  }
  const state = { manifest, manifests: new Map(), linkNodes: new Set(), loadFailures: new Set() }
  let candidate
  // Observe the public Node.parent assignment without changing its result.
  const descriptor = Object.getOwnPropertyDescriptor(original.Node.prototype, 'parent')
  const clock = (event, key) => {
    if (event === 'start' && key === 'idealTree:#root') {
      const node = arb.idealTree
      const edges = [edge]
      edges.get = name => {
        assert.equal(name, 'x')
        return { to: member }
      }
      Object.defineProperties(node, {
        workspaces: { value: mask & 2 ? new Map([['x', member.path]]) : null },
        edgesOut: { value: edges },
      })
      node.meta.checkYarnLock = s => s
      arb.options.allowFile = arb.options.allowDirectory = mask & 32 ? 'none' : 'all'
      Object.defineProperty(arb.options, 'force', { enumerable: false, get () { throw done } })
      if (api === native) {
        throw ready
      }
      Object.defineProperty(original.Node.prototype, 'parent', {
        ...descriptor, set (value) {
          descriptor.set.call(this, value)
          if (value?.sourceReference === owner && this.name === 'x') {
            candidate = this
          }
        },
      })
    }
  }
  const saved = pacote.manifest
  pacote.manifest = manifest
  process.on('time', clock)
  try {
    try {
      await arb.buildIdealTree()
      assert.fail('no placement barrier')
    } catch (error) {
      if (error === ready) {
        const parent = new Api.Node({ path, sourceReference: owner, installLinks: arb.installLinks })
        candidate = await api(arb, state, 'x', specFor('x', raw, path), parent, edge)
        candidate.parent = parent
        assert.equal(state.loadFailures.has(candidate), !!candidate.errors.length)
        assert.equal(state.linkNodes.has(candidate), !!candidate.isLink)
      } else {
        assert.equal(error, done)
      }
    }
    assert(candidate)
    const n = candidate
    return [n === member, n.parent.sourceReference === owner, n.parent.children.get('x') === n, n instanceof Api.Node,
      n instanceof Api.Link, n.name, n.location, n.realpath, n.path, n.resolved, n.package,
      n.isLink && [n.target.package, n.target.linksIn.has(n)], n.packageExtensionsApplied, n.npmExtensionApplied,
      n.errors.map(e => [e === denied, e.name, e.message, e.code, e.package, e.requiredBy])]
  } finally {
    Object.defineProperty(original.Node.prototype, 'parent', descriptor)
    process.off('time', clock)
    pacote.manifest = saved
    assert.deepEqual(files(base), before)
  }
}

const tests = async (compare, protect) => {
  for (const raw of ['^1', 'npm:alias@2', 'file:./local', 'file:../outside',
    'file:./missing', 'file:./broken', 'file:../p.tgz', 'file:' + resolve(path, 'local')]) {
    for (let mask = 0; mask < 64; mask++) {
      const { state } = await compare(sample(raw, mask))
      assert(state.value)
    }
  }
  for (const arg of [1, false, [], {}, ['internal', 'x'], ['rebase', null, 'x'], ['missing', 1]]) {
    const { state } = await protect(() => call('arb.idealCandidate', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-candidate', 'ideal-candidate', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
