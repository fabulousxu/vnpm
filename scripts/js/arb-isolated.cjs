'use strict'

// lib/arborist/isolated-reifier.js constructs these objects for
// test/isolated-mode.js and the linked tree used by reify.
const assert = require('node:assert/strict')
const { call } = require('../../workspaces/arb-client.cjs')
const { shape } = require('./api-live.cjs')
const { run } = require('./arb-live.cjs')
const impl = require('../../workspaces/arborist/lib/isolated-classes.js')
const classes = ['IsolatedNode', 'IsolatedLink']
const keys = ['parent', 'resolved', 'root', 'isInStore', 'inBundle', 'isOwnerWorkspace',
  'isRegistryDependency', 'isRootDependency', 'optional', 'patched', 'isStoreLink']
const flags = ['isRoot', 'isProjectRoot', 'inDepBundle', 'isLink', 'isTop', 'global', 'globalTop',
  'hasInstallScript', 'packageName', 'version']
const variants = [undefined, false, '', 0, null]
const inspect = (kind, mask, config = {}) => (lib, effects) => {
  const C = lib[kind]
  const target = {}
  const pkg = { name: mask % 2 ? 'test' : '', version: mask % 3 ? '1.2.3' : undefined,
    scripts: mask & 4 ? { install: mask & 8, preinstall: mask & 16, postinstall: mask & 32 } : null,
    hasInstallScript: mask & 64 }
  const data = { location: 'loc', realpath: 'a/../store/path', path: 'home', target, package: pkg, name: 'x' }
  for (const [i, name] of keys.entries()) {
    data[name] = mask & (1 << i) ? { i } : variants[(i + mask) % variants.length]
  }
  const counts = new Map()
  const options = new Proxy({ ...data, ...config }, {
    get (obj, k) {
      effects.push(k)
      const value = obj[k]
      counts.set(k, 1 + (counts.get(k) || 0))
      if (config.twice && counts.get(k) > 1) {
        return { next: k }
      }
      if (config.fail === k) {
        throw new Error('synthetic read failure at ' + k)
      }
      return value
    },
  })
  const entry = new C(options)
  const other = new C(data)
  const fresh = ['binPaths', 'children', 'edgesIn', 'edgesOut', 'fsChildren', 'inventory', 'linksIn',
    'meta', 'tops', 'workspaces'].map(k => [entry[k] !== other[k], entry[k].constructor.name])
  const before = flags.map(k => entry[k])
  const same = keys.map(k => entry[k] === data[k])
  effects.push([shape(entry), same, before, fresh, entry.getBundler()])
  const ref = [entry.target === entry, entry.target === target, entry.package === pkg]
  entry.parent = other
  entry.root = entry
  entry.target = other
  entry.children.set('Entry', 10)
  entry.edgesOut.set('demó', 11)
  return [ref, flags.map(k => entry[k]), entry.target === entry, entry.target === other,
    entry.children.get('entry'), entry.edgesOut.get('DEMO\u0301'), other.children.size]
}

const tests = async (compare, protect) => {
  await compare(lib => Object.keys(lib))
  for (const name of classes) {
    await compare(lib => {
      const cls = lib[name]
      return [cls.name, cls.length, Object.entries(Object.getOwnPropertyDescriptors(cls.prototype))
        .map(([k, d]) => [k, d.configurable, d.enumerable, d.writable, !!d.get, !!d.set, d.value?.length])]
    })
    for (let i = 0; i < 2048; i++) {
      await compare(inspect(name, i))
    }
    for (const key of [...keys, 'path', 'location', 'package', 'realpath', 'target', 'name']) {
      await compare(inspect(name, 2047, { fail: key }))
    }
    await compare(inspect(name, 2047, { twice: true }))
    for (const v of [0, '', null, undefined, {}, 1, [], 'z', '/here', false, true]) {
      await compare(lib => new lib[name](v))
      await compare(inspect(name, 2047, { realpath: v }))
      await compare(inspect(name, 2047, { package: v }))
      await compare(inspect(name, 2047, { package: { name: v, version: v, scripts: v } }))
    }
  }
  for (const data of [0, false, {}, [], ['unknown']]) {
    const { state } = await protect(() => call('arb.isolated', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-isolated', 'isolated-classes', impl, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
