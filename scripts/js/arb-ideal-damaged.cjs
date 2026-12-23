'use strict'

// test/arborist/reify.js: host replacement with a non-URL tarball.
// Exercise both metadata retention and deletion without a registry.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { write, graph } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const registry = 'https://registry.test/'
const version = '1.1.1'

const trial = (index, name, tarball, optional, mode, replaceRegistryHost) => async (Api, trace) => {
  const field = optional ? 'optionalDependencies' : 'dependencies'
  const pkg = { name, version, dist: { tarball }, _resolved: registry + 'other.tgz' }
  const record = { name, 'dist-tags': { latest: version }, versions: { [version]: pkg } }
  const packumentCache = new Map([['full:' + registry + name.replace('/', '%2f'), record]])
  const hits = []
  packumentCache.get = function (key) {
    hits.push(key)
    return Map.prototype.get.call(this, key)
  }
  const path = resolve('project-' + index)
  write(path, { 'package.json': JSON.stringify({ name: 'project', version, [field]: { [name]: '^1' } }) })
  const arb = new Api({
    path, registry, packumentCache, offline: true, audit: false, ignoreScripts: true,
    cache: resolve(path, '.cache'), packageLockOnly: mode === 'lock', replaceRegistryHost,
  })
  const before = snapshot(path)
  try {
    const tree = mode === 'tree' ? await arb.buildIdealTree() : await arb.reify()
    const item = tree.children.get(name)
    if (mode === 'tree') {
      assert.deepEqual(snapshot(path), before)
    }
    if (mode === 'install') {
      assert.equal(item, undefined)
      assert(!fs.existsSync(resolve(path, 'node_modules', name)))
    } else {
      assert.equal(item.resolved, tarball)
      assert.equal(item.package._resolved, tarball)
      assert.equal(item.version, version)
    }
    assert.equal(pkg._resolved, tarball)
    assert.equal(hits.length, 1)
    assert(!fs.existsSync(resolve(path, '.cache')))
    return graph(tree, Api)
  } finally {
    trace.push(hits, [...packumentCache], snapshot(path))
    if (Api === original) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (const name of ['demo', '@org/demo']) {
    for (const tarball of ['not a locator', 'unusable text 22']) {
      for (const optional of [false, true]) {
        for (const mode of ['tree', 'lock', 'install']) {
          for (const host of ['always', 'never', 'npmjs']) {
            const { state, logs } = await compare(trial(index++, name, tarball, optional, mode, host))
            assert(!state.error)
            const warned = logs.some(([level, key, text]) =>
              level === 'warn' && key === 'reify' && text.startsWith('invalid or damaged lockfile'))
            assert.equal(warned, mode === 'install')
          }
        }
      }
    }
  }

  const bad = 'unusable text'
  const raw = { name: 'demo', version, dist: { tarball: bad } }
  const fields = (pkg, keys = [version]) => [false, 'demo', '1', null, pkg, keys]
  const inspect = row => call('arb.idealDamaged', row)
  const [address, edits] = inspect(fields(raw))
  assert.equal(address, null)
  assert(edits.some(([op, key, value]) => op === 'set' && key === '_resolved' && value === bad))
  for (const [row, code] of [
    [[true, ...fields(raw).slice(1)], 'ERR_INVALID_URL'],
    [fields({ ...raw, name: 'other' }), 'EMANIFESTMISMATCH'],
    [fields({ ...raw, _id: 'other@' + version }), 'EMANIFESTMISMATCH'],
    [fields(raw, []), 'EMANIFESTMISMATCH'],
    [fields(raw, ['1.2.3', version]), 'EMANIFESTMISMATCH'],
    [fields({ name: 'demo', version, _resolved: bad }), 'EPACKUNSAFE'],
    ...['', 'demo', '1.1.1 - 1.1.2', 'file:package file.tgz', 'text file.tgz', 'one two/three',
      'bad text\\test', 'bad text\x00', 'bad text\n', 'bad text\x7f', 'a b:c']
      .map(tarball => [fields({ ...raw, dist: { tarball } }), 'ERR_INVALID_URL']),
    [fields(raw, [false]), 'EAPIPROTOCOL'], [null, 'EAPIPROTOCOL'],
    [[], 'EAPIPROTOCOL'], [fields(null), 'EAPIPROTOCOL'],
  ]) {
    const { state } = await protect(() => inspect(row))
    assert.equal(state.error.properties[1][0][3][1], code)
  }
}

run('arb-ideal-damaged', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
