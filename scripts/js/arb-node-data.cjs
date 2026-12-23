'use strict'

// test/node.js constructor defaults, system-root paths and dummy nodes.
// Also isolate PackageJson.syncNormalize so failed construction cannot
// hide a manifest mutation, alias change or extra property read.
const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const slot = require('../../workspaces/arb-node-slots.cjs')
const { initialize, normalize, NodeData, prepare } = require('../../workspaces/arb-node-data.cjs')
const PackageJson = old('@npmcli/package-json')
const Node = old('@npmcli/arborist/lib/node.js')

class Part extends NodeData {
  constructor (opts) {
    super()
    initialize(this, opts)
    prepare(this, this)
  }

  get package () { return this[slot.pkg] }
}

const changes = (m, bundle, scripts) => (C, effects) => {
  const prod = { a: '1', b: '2' }
  const raw = {
    name: m & 1 ? 'abc' : undefined, version: m & 2 ? '1' : null,
    _old: true, _id: 'kept', bin: ['bin/x'], directories: { bin: 'path' },
    ...(m & 4 ? { bundledDependencies: bundle } : { bundleDependencies: bundle, bundledDependencies: true }),
    overrides: [undefined, null, {}, { x: '2' }, 'x', [], [1], 1][m >> 3 & 7],
    scripts: structuredClone(scripts),
    dependencies: m & 64 ? prod : undefined, optionalDependencies: m & 128 ? { a: '2' } : null,
    funding: [null, 4, '', 'fund'][m >> 8 & 3],
  }
  const s = raw.scripts
  const receiver = new Proxy(raw, {
    get (obj, key) { effects.push(['get', String(key)]); return obj[key] },
    has (obj, key) { effects.push(['has', String(key)]); return key in obj },
    deleteProperty (obj, key) { effects.push(['delete', key]); return Reflect.deleteProperty(obj, key) },
    set (obj, key, value) { effects.push(['set', key]); return Reflect.set(obj, key, value) },
  })
  let result
  if (C === Part) {
    result = normalize(receiver)
  } else {
    const pkg = new PackageJson()
    pkg.fromContent(receiver)
    pkg.syncNormalize()
    result = pkg.content
  }
  return [result === receiver, raw, Object.keys(raw), prod, raw.dependencies === prod,
    raw.scripts === s, raw.bundleDependencies === bundle, s]
}
const construct = (m, path, pkg) => (C, effects) => {
  const data = structuredClone(pkg)
  const sourceReference = m & 4 ? { package: { name: 'source', version: '1', _id: 'untouched' } } : null
  const link = {}
  const error = new Error('load')
  const options = {
    path, realpath: m & 2 ? '/real/dir' : null, pkg: data, sourceReference, name: m & 1 ? 'named' : undefined,
    legacyPeerDeps: m & 8, installLinks: m & 16, global: !!(m & 16), dev: false,
    dummy: m & 32, isInStore: m & 64, linksIn: m & 128 ? [link] : undefined,
    extraneous: m & 64, error: m & 32 ? error : null, integrity: m & 16 ? 'ci' : undefined,
    resolved: m & 8 ? 'override' : null, patched: m & 16, inert: m & 1,
  }
  const n = new C(new Proxy(options, {
    get (obj, k) { effects.push('get:' + String(k)); return obj[k] },
  }))
  const fields = ['queryContext', 'name', 'path', 'global', 'realpath', 'resolved', 'integrity',
    'installLinks', 'legacyPeerDeps', 'dummy', 'dev', 'optional', 'devOptional', 'peer', 'extraneous',
    'inert', 'patched', 'packageExtensionsApplied', 'npmExtensionApplied', 'isInStore']
  const meta = { add: node => effects.push(['add', n === node, node.meta === meta]) }
  n.meta = meta
  return [fields.map(k => n[k]), n.package, n.package === data, n.sourceReference === sourceReference,
    n.package === sourceReference?.package, n.linksIn.has(link), link[slot.target], n.errors[0] === error, n.meta === meta]
}

const tests = async (compare, protect) => {
  const scripts = [undefined, null, 'x', { a: './node_modules/.bin/x', b: 2 }, ['abc', false]]
  const bundles = [undefined, null, [], 4, {}, { c: '2' }, false, true, ['a']]
  for (let i = 0; i < 1024; i++) {
    for (const bundle of bundles) {
      await compare(changes(i, bundle, scripts[i % scripts.length]))
    }
  }
  for (const pkg of [{}, { name: 'foo', version: '1.2.3', _integrity: 'i' }, false, null, [],
    { name: '@s/p', _resolved: 'file:/a', _where: '/here' }, { name: 'a', _resolved: 'file:/a' },
    { name: 'lib', _resolved: 'https://repo.invalid/a.tgz' }]) {
    for (const path of [undefined, '/', '/p', './path', '/a/@s/pkg']) {
      for (let i = 0; i < 64; i++) {
        await compare(construct(i | (i % 4 << 6), path, pkg))
      }
    }
  }
  for (const receiver of ['frozen', 'sealed', 'recursive', 'shared']) {
    await compare(C => {
      const same = { a: '1' }
      const pkg = { name: 'n', version: '1.2.3', dependencies: same, optionalDependencies: same,
        funding: 'url', scripts: { x: 2 }, overrides: 0, bundleDependencies: false }
      if (receiver === 'frozen') {
        Object.freeze(pkg)
      } else if (receiver === 'sealed') {
        Object.seal(pkg)
      } else if (receiver === 'recursive') {
        pkg.extra = pkg
      }
      const p = new PackageJson()
      p.fromContent(pkg)
      if (C === Part) {
        normalize(pkg)
      } else {
        p.syncNormalize()
      }
      return [Object.keys(pkg), pkg.extra === pkg, same, pkg.funding, pkg.scripts, pkg.overrides, pkg._id]
    })
  }
  for (const data of [false, '', {}, [], ['source']]) {
    const { state } = await protect(() => call('arb.nodeData', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-node-data', 'node', Part, tests, Node)
  .catch(error => { console.error(error); process.exitCode = 1 })
