'use strict'

// workspaces/arborist/test/shrinkwrap.js, legacy v1 conversion and lazy
// recovery. The reference receives each serialized lock through loadFiles.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const legacy = require('../../workspaces/arb-legacy-lock.cjs')
const Shrink = old('@npmcli/arborist/lib/shrinkwrap.js')
const path = resolve('absent-project')
const reference = {
  empty: () => new Shrink({ path }),
  convert: async data => {
    class Example extends Shrink {
      get loadFiles () {
        return Promise.resolve([JSON.stringify(data)])
      }
    }
    return (await new Example({ path }).load()).data.packages
  },
}
const native = {
  empty: () => ({
    path, data: null,
    get (key) { return legacy.get(this, new Map(), null, key) },
    delete (key) { return legacy.remove(this, new Map(), key) },
  }),
  convert: async input => {
    const data = { ...structuredClone(input), lockfileVersion: 3, requires: true, packages: {} }
    legacy.convert({ data, path }, {})
    return data.packages
  },
}

const lazy = (name, row, key, flags) => (api, effects) => {
  const tree = api.empty()
  const target = structuredClone(row)
  const trace = new Proxy(target, { get (obj, prop) {
    effects.push(String(prop))
    return obj[prop]
  } })
  const inner = { requires: true, dependencies: { [name]: trace, keep: { version: '*' } } }
  const cached = { name: 'cached' }
  const packages = flags & 1 ? { [key]: cached } : {}
  tree.data = flags & 2 ? { packages, ...inner } :
    { packages, dependencies: { '@s/p': inner } }
  const input = flags & 4 ? resolve(path, key) : './space/../' + key
  const a = tree.get(input)
  const b = tree.get(key)
  const before = shape(packages)
  const result = tree.delete(input)
  const after = shape(packages)
  const c = tree.get(input)
  return [a, b, c, a === b, a === cached, a.requires === target.requires,
    result, before, after, tree.data]
}

const fix = (parent, child, outer, local, name) => async api => {
  const dep = mask => ({ version: '2.0.0', dev: !!(mask & 1), optional: !!(mask & 2) })
  const pkg = { ...dep(parent), requires: { [name]: '^2', missing: '*', top: '3' } }
  if (local & 1) {
    pkg.version = 'file:./workspace'
  }
  if (local & 2) {
    pkg.dependencies = { [name]: dep(child) }
  }
  const dependencies = { parent: pkg, top: { version: '3.0.0', dev: true } }
  if (local & 4) {
    dependencies[name] = dep(outer)
  }
  return api.convert({ name: 'root', lockfileVersion: 1, dependencies })
}

const tests = async (compare, protect) => {
  for (const method of ['get', 'delete']) {
    await compare(api => api.empty()[method](''))
    for (const key of ['', 'sub', 'other/sub', 'node_modules', 'node_modules/a/node_modules/b',
      'node_modulesfoo/a', 'packages/a/node_modules/b', 'node_modules/a/node_modules',
      'node_modules/@s/x', 'node_modules/node_modules/a', '../sibling', undefined, null, []]) {
      await compare(api => {
        const tree = api.empty()
        tree.data = { name: 'r', version: '1.0.0', packages: {}, dependencies: {
          a: { version: '1' }, '@s/x': { version: '2' }, 'node_modules/a': { dev: true },
          'other/sub': { optional: true }, 'packages/a': { dependencies: { b: { version: '3' } } },
        } }
        return [tree[method](key), tree.data]
      })
    }
  }
  for (const version of [undefined, null, '', '1', '1.0.0', '*', 'npm:y@1.0.0', 'npm:@s/a@*',
    'https://example.test/x/-/x-2.0.0.tgz', 'https://example.test/unknown',
    'file:packages/a', 'file:../x-3.0.0.tgz', 'github:example/demo#main', 'not a spec!',
    7, {}]) {
    for (const resolved of [undefined, 'file:../x.tgz', 'https://example.test/y/-/y-1.0.0.tgz']) {
      for (let flags = 0; flags < 16; flags++) {
        const name = flags & 8 ? '@s/x' : 'x'
        const key = (flags & 2 ? '' : 'node_modules/@s/p/') + 'node_modules/' + name
        const record = { version, resolved, requires: flags & 4 ? { child: '*' } : true,
          dev: flags & 1, optional: flags & 2, integrity: flags & 8 ? 'digest' : null, bundled: flags & 4 }
        await compare(lazy(name, record, key, flags))
      }
    }
  }
  for (const name of ['x', '@s/a']) {
    for (let i = 0; i < 512; i++) {
      await compare(fix(i & 3, i >> 2 & 3, i >> 4 & 3, i >> 6, name))
    }
  }
  for (const item of [null, {}, { version: 'file:.' }, { version: 'file:node_modules/x' },
    { version: 'file:./p', dependencies: { child: { version: '1.0.0' } } }]) {
    await compare(api => api.convert({ dependencies: { x: item, y: { version: 'file:./p' } } }))
  }
  for (const data of [[], true, ['path'], ['resolve', false, 'x'], ['child', 'x', []]]) {
    const { state } = await protect(() => call('arb.legacyLock', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-legacy-lock', 'shrinkwrap', native, tests, reference)
  .catch(error => { console.error(error); process.exitCode = 1 })
