'use strict'

// test/arborist/reify.js: should preserve exact ranges, missing actual
// tree / valid custom hosted git url. No archive or Git fetch is made.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { write, graph, files } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const registry = 'https://registry.test/'
const version = '1.1.1'
const addresses = [
  'git+ssh://git@packages.test:a/b/c.git#named',
  'git+ssh://git@packages.test/a/b/c.git#main',
  'git+ssh://git@packages.test:2200/a/b.git#branch',
  'https://registry.test/demo/-/demo-1.1.1.tgz',
]
const trial = (index, name, tarball, indirect, optional, range) => async (Api, trace) => {
  const field = optional ? 'optionalDependencies' : 'dependencies'
  const deps = { [field]: { [name]: range } }
  const pkg = { name, version, dist: { tarball }, _resolved: 'unrelated', dependencies: {} }
  const doc = item => ['full:' + registry + item.name.replace('/', '%2f'), {
    name: item.name, 'dist-tags': { latest: version }, versions: { [version]: item },
  }]
  const parent = { name: 'parent', version, dist: { tarball: registry + 'parent.tgz' }, ...deps }
  const packumentCache = new Map([doc(pkg), doc(parent)])
  const read = packumentCache.get
  const hits = []
  packumentCache.get = function (key) {
    hits.push(key)
    return read.call(this, key)
  }
  const path = resolve('case-' + index)
  if (Api === original) {
    write(path, { 'package.json': JSON.stringify({
      name: 'project', version, ...(indirect ? { dependencies: { parent: '^1' } } : deps),
    }) })
  }
  const arb = new Api({ path, registry, packumentCache, offline: true, ignoreScripts: true })
  const before = files(path)
  try {
    const tree = await arb.buildIdealTree()
    const item = tree.children.get(name)
    assert.equal(item.version, version)
    assert.equal(item.resolved, tarball)
    assert.equal(item.package._resolved, tarball)
    assert.equal(item.errors.length, 0)
    return graph(tree, Api)
  } finally {
    trace.push(hits, [...packumentCache])
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (const name of ['demo', '@org/demo']) {
    for (const url of addresses) {
      for (const indirect of [false, true]) {
        for (const optional of [false, true]) {
          for (const range of ['1.1.1', '^1']) {
            const { state } = await compare(trial(index++, name, url, indirect, optional, range))
            assert(!state.error)
          }
        }
      }
    }
  }
  const verify = raw => [true, 'demo', '1', null, raw, [version]]
  const custom = { name: 'demo', version, dist: { tarball: addresses[0] } }
  const fields = (raw, versions = [version]) => [false, 'demo', '1', null, raw, versions]
  const inspect = row => call('arb.idealLocator', row)
  for (const [row, code] of [
    [verify(custom), 'ERR_INVALID_URL'],
    [fields({ ...custom, name: 'other' }), 'EMANIFESTMISMATCH'],
    [fields({ ...custom, _id: 'other@' + version }), 'EMANIFESTMISMATCH'],
    [fields(custom, []), 'EMANIFESTMISMATCH'],
    [fields(custom, [version, '1.1.2']), 'EMANIFESTMISMATCH'],
    [fields({ ...custom, dist: {}, _resolved: addresses[0] }), 'EPACKUNSAFE'],
    [fields({ ...custom, dist: { tarball: 'file:demo.tgz' } }), 'ERR_INVALID_URL'],
    [fields({ ...custom, dist: { tarball: 'git+ssh://git@host.test:a/b\x00' } }), 'ERR_INVALID_URL'],
    [fields(custom, [null]), 'EAPIPROTOCOL'],
    [null, 'EAPIPROTOCOL'], [[], 'EAPIPROTOCOL'], [fields(null), 'EAPIPROTOCOL'],
  ]) {
    const { state } = await protect(() => inspect(row))
    assert.equal(state.error.properties[1][0][3][1], code)
  }
  for (const url of addresses.slice(0, 3)) {
    const { state } = await protect(() => call('arb.idealFetch', [
      '/', '/', '', 'demo', url, { git: 'none' }, true,
    ]))
    assert.equal(state.error.properties[1][0][3][1], 'EALLOWGIT')
  }
}

run('arb-ideal-locator', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
