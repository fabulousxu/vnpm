'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const native = require('../../workspaces/arb-install-checks.cjs')
const original = old('npm-install-checks')

const track = (obj, log, field) => new Proxy(obj, { get (target, key) {
  log.push([field, String(key)])
  return target[key]
} })

const engine = (node, npm, major, minor, force) => (api, effects) => {
  const engines = track({ node: major, npm: minor }, effects, 'engines')
  const target = track({ engines, _id: 'name@1.0.0' }, effects, 'target')
  try {
    return api.checkEngine(target, npm, node, force)
  } catch (error) {
    if (error.code === 'EBADENGINE') {
      assert.equal(error.required, engines)
      assert.equal(error.current.node, node)
      assert.equal(error.current.npm, npm)
    }
    throw error
  }
}

const platform = (pkg, settings, force) => (api, effects) => {
  const target = track({ _id: 'pkg@1', ...pkg }, effects, 'target')
  const env = track({ ...settings }, effects, 'environment')
  return api.checkPlatform(target, force, env)
}

const tests = async (compare, protect) => {
  const versions = ['', undefined, null, '1.2.3', 'v1.2.3', '1.2.3-pre.3', '1.3.0-beta', '2.0.0',
    'v22.13.0', 'invalid', '1.2', 12]
  const ranges = [undefined, null, '', '*', '1.2.x', '>1.2.3', '^1.2.3', '^1.2.3-beta.3',
    '~1.2.3', '>=1.2.3 <2', '^1 || >=2.0.0', '1 - 3', '!invalid', 4, {}, ['1']]
  for (const [i, v] of versions.entries()) {
    for (const [j, r] of ranges.entries()) {
      for (const [k, s] of ranges.entries()) {
        const npm = versions[(i + j + k) % versions.length]
        await compare(engine(v, npm, r, s, false))
        await compare(engine(v, npm, r, s, true))
      }
    }
  }
  for (const pkg of [{}, null, { engines: null }, { engines: false }, { engines: '' }]) {
    await compare(api => api.checkEngine(pkg, '1.0.0', 'v1.0.0'))
  }
  const values = [undefined, '', null, false, [], 'any', 'linux', 'x64', 'musl', ['!win32'],
    ['linux', '!linux'], ['any', 'darwin'], ['!any'], ['!x64', 'arm64'], ['glibc', 'musl'],
    ['!linux', null], ['x64', 1], [null], { invalid: 1 }, true, ['!other', '!linux']]
  for (const settings of [{}, { os: 'linux', cpu: 'x64', libc: 'glibc' }, { os: 'darwin', cpu: 'arm64' },
    { os: 'linux', cpu: 'arm64', libc: 'musl' }, { os: 'other', cpu: 'other', libc: null }]) {
    for (const [i, os] of values.entries()) {
      for (const [j, cpu] of values.entries()) {
        const libc = values[(i + j * 2) % values.length]
        await compare(platform({ os, cpu, libc }, settings, false))
      }
      await compare(platform({ os }, settings, true))
    }
  }
  for (const value of values) {
    for (const key of ['os', 'cpu', 'libc']) {
      await compare(platform({ [key]: value }, {}, false))
    }
  }
  for (const key of ['os', 'cpu', 'libc']) {
    for (const value of ['!linux', '!musl', '!!other', 'any', '']) {
      for (const list of [['!linux', 'other'], ['!musl', '!libc', 'bsd'], ['!!other', 'ok'],
        ['!any', 'any'], ['!!linux', '!linux'], ['any'], []]) {
        await compare(platform({ [key]: list }, { [key]: value }, false))
      }
    }
  }
  for (const input of [[], false, {}, ['check', true, []], ['check', null, 0],
    ['family', {}], ['engines', 1, '', null, true, false], ['engines', '', '', null, null, 1],
    ['report', 0, []], ['report', true, [null]]]) {
    const { state } = await protect(() => call('arb.installChecks', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-install-checks', 'install-checks', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
