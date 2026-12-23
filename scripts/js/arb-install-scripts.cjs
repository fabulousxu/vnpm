'use strict'

// Inspect inert manifest text only. No lifecycle command is executed.
const assert = require('node:assert/strict')
const { mkdirSync, readFileSync, writeFileSync } = require('node:fs')
const { join, resolve } = require('node:path')
const { call } = require('../../workspaces/arb-client.cjs')
const { run } = require('./arb-live.cjs')
const read = require('../../workspaces/arborist/lib/install-scripts.js')

const views = ['https://host/x/-/x-1.tgz', 'http://host/@s/dir/-/dir-1.2.3', 'file:local',
  'https://host/x/-/y-1', 'https://host/x/-/-1', 'https://host//-/x-1', undefined, '', 'other']
const content = { preinstall: 'pre text', install: 'install text', postinstall: 'post text', prepare: 'prepare text' }

const explicit = (path, mask, resolved, registry) => (get, events) => {
  const watched = (target, prefix) => new Proxy(target, {
    get (object, key) {
      events.push(prefix + '.' + String(key))
      return object[key]
    },
  })
  const scripts = {}
  Object.entries(content).forEach(([k, v], i) => {
    if (mask & (1 << i)) {
      scripts[k] = mask & 16 ? { text: v } : v
    }
  })
  const pkg = watched({ scripts: watched(scripts, 'scripts'), gypfile: !!(mask & 32) }, 'pkg')
  return get(watched({ package: pkg, path, resolved, isRegistryDependency: registry }, 'node'))
}

const disk = (path, mask, version, flag) => async (get, events) => {
  const scripts = Object.freeze(mask & 1 ? { postinstall: 'from lock' } : {})
  const pkg = Object.freeze({ scripts, version, gypfile: mask & 2 ? false : undefined })
  const node = Object.freeze({ package: pkg, path, hasInstallScript: flag,
    isRegistryDependency: mask & 4 ? false : undefined, resolved: views[0] })
  const result = await get(node)
  assert.equal(node.package, pkg)
  assert.equal(node.package.scripts, scripts)
  events.push(Object.keys(result), pkg)
  return result
}

const tests = async (compare, protect) => {
  await compare(get => [get === get.getInstallScripts, get.length, get.name, Object.keys(get)])
  const root = resolve('manifests')
  mkdirSync(root)
  const empty = join(root, 'none')
  for (const resolved of views) {
    for (const registry of [true, false, undefined, 'true']) {
      for (let mask = 0; mask < 64; mask++) {
        const row = await compare(explicit(empty, mask, resolved, registry))
        assert.equal(row.state.promise, true)
      }
    }
  }
  const samples = [null, '', '{', 'null', '[]', '1', '"raw"', '{}', '{"name":"a"}',
    JSON.stringify({ version: '1', scripts: content }), JSON.stringify({ version: '2', scripts: content }),
    JSON.stringify({ version: '1', scripts: { install: 1, postinstall: 'aux', prepare: ['no'] } }),
    '\uFEFF' + JSON.stringify({ version: '1', scripts: { install: 'node_modules/.bin/p' } }),
    JSON.stringify({ version: '1', scripts: { prepare: 'local' } }),
    JSON.stringify({ version: 1, scripts: false }), JSON.stringify({ version: '1', scripts: [] })]
  for (const [i, text] of samples.entries()) {
    for (const gyp of ['none', 'file', 'dir']) {
      const path = join(root, i + '-' + gyp)
      mkdirSync(path)
      const manifest = join(path, 'package.json')
      const native = join(path, 'binding.gyp')
      if (text !== null) {
        writeFileSync(manifest, text)
      }
      if (gyp === 'file') {
        writeFileSync(native, 'metadata')
      } else if (gyp === 'dir') {
        mkdirSync(native)
      }
      for (const version of [undefined, '1', '2', 1]) {
        for (const flag of [undefined, true, false, 'yes']) {
          for (let mask = 0; mask < 8; mask++) {
            const row = await compare(disk(path, mask, version, flag))
            assert.equal(row.state.promise, true)
          }
        }
      }
      if (text !== null) {
        assert.equal(readFileSync(manifest, 'utf8'), text)
      }
      if (gyp === 'file') {
        assert.equal(readFileSync(native, 'utf8'), 'metadata')
      }
    }
  }
  for (const node of [null, undefined, {}, { package: { scripts: null }, path: empty },
    { package: { scripts: { prepare: 'p' } }, resolved: Symbol('test') }]) {
    await compare(get => get(node))
  }
  for (const input of [[], {}, false, 1, ['disk'], ['disk', false], ['disk', []]]) {
    const { state } = await protect(() => call('arb.installScripts', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-install-scripts', 'install-scripts', read, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
