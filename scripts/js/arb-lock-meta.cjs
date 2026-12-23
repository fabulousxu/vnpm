'use strict'

// workspaces/arborist/test/shrinkwrap.js, metaFromNode and checkYarnLock.
// Include property reads, reference sharing and absent vs own undefined.
const assert = require('node:assert/strict')
const { run, old } = require('./arb-live.cjs')
const { shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Shrink = old('@npmcli/arborist/lib/shrinkwrap.js')
const reference = {
  metadata: Shrink.metaFromNode,
  checkYarnLock: (state, raw, options) => Shrink.prototype.checkYarnLock.call(state, raw, options),
  parse: old('npm-package-arg'),
  ...old('@npmcli/arborist/lib/override-resolves.js'),
}
const native = {
  ...require('../../workspaces/arb-lock-meta.cjs'),
  parse: require('../../workspaces/arb-spec.cjs').parse,
  ...require('../../workspaces/arborist/lib/override-resolves.js'),
}

const trace = (effects, name, value, fail) => new Proxy(value, {
  get (target, key) {
    effects.push([name, String(key)])
    if (key === fail) {
      throw new Error('read ' + name + '.' + String(key))
    }
    return target[key]
  },
})

const record = (mask, name, path, resolved, field, fail) => (api, effects) => {
  const list = ['one', 'two']
  const obj = { x: '1' }
  const pkg = {
    version: '1.2.3', dependencies: obj, optionalDependencies: {}, peerDependencies: obj,
    peerDependenciesMeta: { y: { optional: true } }, bundleDependencies: list,
    acceptDependencies: obj, funding: [], engines: obj, os: list, cpu: list, libc: list,
    _integrity: 'from-pkg', license: field, hasInstallScript: !!(mask & 1), bin: obj,
    deprecated: 'old', workspaces: list, devDependencies: mask & 2 ? {} : obj, scripts: obj,
  }
  const node = {
    isLink: mask & 1024, name: mask & 512 ? 'other' : name, packageName: name, realpath: path,
    isTop: mask & 256, isRegistryDependency: mask & 128, patched: mask & 8, inBundle: mask & 4,
    hasInstallScript: mask & 2, integrity: mask & 32 ? 'from-node' : null,
    packageExtensionsApplied: mask & 1 ? list : false, npmExtensionApplied: mask & 1 ? obj : null,
    package: trace(effects, 'pkg', pkg, fail), path: '/cwd/x', resolved,
    peer: mask & 1, dev: mask & 2, optional: mask & 4, devOptional: mask & 8, extraneous: mask & 16,
  }
  const proxy = trace(effects, 'node', node, fail)
  if (mask & 64) {
    node.root = proxy
  }
  const options = trace(effects, 'options', { omitLockfileRegistryResolved: mask & 32 }, fail)
  const meta = api.metadata(proxy, '/cwd', options)
  return [meta, Object.entries(meta).map(([key, v]) => [key, [list, obj, field, pkg[key]].indexOf(v)])]
}

const hint = (raw, value, mode) => (api, effects) => {
  const spec = api.parse(raw)
  const options = { integrity: 'old' }
  const yarnLock = mode === 0 ? null : { entries: {
    get (key) {
      effects.push(['get', key])
      return value && trace(effects, 'entry', value)
    },
  } }
  const state = trace(effects, 'tree', { yarnLock, loadedFromDisk: mode === 1 })
  try {
    const pinned = api.checkYarnLock(state, mode === 2 ? spec : raw, options)
    return [pinned.toJSON(), pinned === spec]
  } finally {
    effects.push(shape(options))
  }
}

const tests = async (compare, protect) => {
  for (const omitLockfileRegistryResolved of [undefined, false, true, null, 0, '', 1, [], 'false']) {
    for (const value of [null, undefined, '', 'x', {}, ['a']]) {
      await compare(api => {
        const result = api.overrideResolves(value, { omitLockfileRegistryResolved })
        return [result, result === value]
      })
    }
  }
  await compare(api => api.overrideResolves('x'))
  for (let mask = 0; mask < 2048; mask++) {
    for (const [name, folder] of [['@foo/x', '/cwd/@foo/x/'], ['a', '/cwd/b']]) {
      await compare(record(mask, name, folder, 'file:../local', { type: 'BSD' }))
    }
  }
  for (const license of [false, 0, null, undefined, 1, '', 'MIT', [], ['z'], {}, { type: '' },
    { type: [1] }, Object.create({ type: 'Apache' })]) {
    for (const resolved of [undefined, 'x', 'https://example.test/pkg.tgz', 'file:../p.tgz']) {
      for (const name of [undefined, 'x']) {
        await compare(record(0, name, undefined, resolved, license))
      }
    }
  }
  for (const key of ['isLink', 'package', 'peerDependencies', 'license', 'root', 'realpath',
    'devDependencies', 'integrity', 'resolved', 'isRegistryDependency', 'omitLockfileRegistryResolved',
    'extraneous', 'peer', 'dev', 'optional', 'devOptional']) {
    await compare(record(384, 'x', '/cwd/x', 'file:../p', true, key))
  }
  for (const raw of ['x', 'x@^1', '@s/n@*', 'x@npm:y@^1', 'x@file:../local']) {
    for (const resolved of [undefined, null, '', 'file:../local', 'https://example.test/x.tgz',
      'https://registry.yarnpkg.com/x/-/x-1.0.0.tgz', 'http://registry.npmjs.org/y/-/y-2.0.0.tgz',
      'https://registry.npmjs.org/@s/n/-/n-1.0.0.tgz', 'https://registry.npmjs.org/other', 7]) {
      for (const version of [undefined, '', '1.0.0', '2.0.0']) {
        for (const mode of [0, 1, 2, 3]) {
          await compare(hint(raw, { version, resolved, integrity: 'new' }, mode))
        }
      }
    }
    await compare(hint(raw, null, 3))
  }
  for (const data of [[], {}, ['folder', null, 'a'], ['source', 'a', 'b'],
    ['pin', 'x', '1', 'url', ['a']], ['pin', 'x', '1', 'url', {}]]) {
    const { state } = await protect(() => call('arb.lockMeta', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-lock-meta', 'shrinkwrap', native, tests, reference)
  .catch(error => { console.error(error); process.exitCode = 1 })
