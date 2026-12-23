'use strict'

// build-ideal-tree.js: incomplete manifest from proxy registry prunes
// optional dep. Use the caller's metadata map to observe repeated reads.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { write, graph, files } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist')
const original = old('@npmcli/arborist')
const registry = 'https://registry.test/'
const version = '1.0.0'
const pkg = (name, fields) => ({ name, version, dist: { tarball: registry + name + '.tgz' }, ...fields })
const trial = (path, name, transitive, optional, value, withId) => async (Api, effects) => {
  const key = optional ? 'optionalDependencies' : 'dependencies'
  const deps = { [key]: { [name]: '1' } }
  const entry = pkg(name, { ...withId && { _id: name + '@' + version }, dependencies: {} })
  if (value === undefined) {
    delete entry.version
  } else {
    entry.version = value
  }
  const doc = item => {
    const { name } = item
    return ['full:' + registry + name.replace('/', '%2f'),
      { name, 'dist-tags': { latest: version }, versions: { [version]: item } }]
  }
  const packumentCache = new Map([doc(entry), doc(pkg('parent', deps))])
  const get = packumentCache.get
  const reads = []
  packumentCache.get = function (key) {
    reads.push(key)
    return get.call(this, key)
  }
  const arb = new Api({ path, registry, packumentCache, offline: true, ignoreScripts: true })
  const before = files(path)
  try {
    const tree = await arb.buildIdealTree()
    const [node] = [...tree.inventory.query('name', name)].filter(n => n.root === tree)
    assert(node)
    assert.equal(node.inert, true)
    assert.equal(node.errors[0].code, 'EINCOMPLETEMANIFEST')
    assert.equal(node.errors[0].message, 'incomplete manifest for ' + name + ', missing version')
    if (transitive) {
      assert.equal(tree.children.get('parent').version, version)
    }
    return graph(tree, Api)
  } finally {
    effects.push([reads, [...packumentCache]])
    assert.equal(reads.length, transitive ? 2 : 1)
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (const name of ['child', '@scope/child']) {
    for (const transitive of [true, false]) {
      for (const optional of [true, false]) {
        const key = optional ? 'optionalDependencies' : 'dependencies'
        const deps = transitive ? { devDependencies: { parent: '^1' } } : { [key]: { [name]: '1' } }
        const path = write(resolve('project-' + index++), {
          'package.json': JSON.stringify({ name: 'project', version, ...deps }),
        })
        for (const value of [undefined, '', null]) {
          for (const withId of [false, true]) {
            const { state } = await compare(trial(path, name, transitive, optional, value, withId))
            if (optional) {
              assert(!state.error)
            } else {
              assert.equal(state.error.message, 'incomplete manifest for ' + name + ', missing version')
            }
          }
        }
      }
    }
  }
  for (const flags of [null, [], [false], [1, 'a', '1', {}, {}], [false, 'a', '1', {}, null],
    [false, 'demo', 'file:./a', null, { name: 'demo' }]]) {
    const outcome = await protect(() => call('arb.idealMissing', flags))
    assert.equal(outcome.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-missing', 'arborist/index', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
