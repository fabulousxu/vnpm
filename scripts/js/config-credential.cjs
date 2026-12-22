'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const candidate = require('../../workspaces/config/lib/index.js')
const nerf = require('../../workspaces/config/lib/nerf-dart.js')
const tag = '@npmcli/config'
const paths = '@npmcli/config/lib/nerf-dart.js'
const registry = 'https://example.invalid:443/r/'
const other = 'https://example.invalid/x/@pkg?type=1#f'
const fields = ['token', 'username', 'password', 'certfile', 'keyfile']
const values = ['synthetic-token', 'alice', 'r:a:名', 'c', 'k']
const encode = value => Buffer.from(value).toString('base64')
const fixture = { '_authToken': 'synthetic', username: 'fixture', _password: encode('p:a'),
  _auth: encode('name:pass:test'), email: 'test@example.invalid', keyfile: 'key', certfile: 'cert' }
const scoped = (base, key) => base + ':' + key
const base = '//example.invalid/r/'
const roots = [base, '//example.invalid/x/']
const loaded = use => async (Config, opts, effects) => {
  const root = process.cwd()
  const c = new Config({ npmPath: root, cwd: root, definitions: { registry: { type: String, default: registry },
    userconfig: { type: String, default: resolve('user') } }, shorthands: {}, env: { PREFIX: root },
    argv: [], setEnvs: false, excludeNpmCwd: true })
  await c.load()
  const snapshot = () => ['user', 'project', 'cli'].map(where => {
    const layer = c.data.get(where)
    return [where, Object.entries(layer.raw), Object.entries(layer.data), layer.valid]
  })
  for (const name of ['set', 'delete', 'get']) {
    const method = c[name].bind(c)
    c[name] = (...args) => {
      effects.push([name, ...args])
      return method(...args)
    }
  }
  try {
    return use(c, effects)
  } finally {
    effects.push(snapshot())
  }
}
const fill = c => {
  for (const name of ['user', 'project']) {
    for (const key of ['-authtoken', '_authtoken', ...Object.keys(fixture)]) {
      c.set(key, fixture[key] || 'obsolete', name)
    }
    for (const scope of roots) {
      for (const key of ['always-auth', ...Object.keys(fixture)]) {
        c.set(scoped(scope, key), fixture[key] || true, name)
      }
    }
  }
}

const tests = async (compare, protect) => {
  for (const host of ['example.invalid', 'alice:synthetic@EXAMPLE.invalid:443', '例子.invalid:1234',
    '[::1]:8765', '127.1', 'a.b.']) {
    for (const path of ['', '/', '/r/', '/a/b', '/r/x/y/', '/r/@name%2fpackage', '/r/a/../',
      '/r/%2E%2e/t', '/q//a%20b/', '/p?write=true#hash', '/a/b#x', '/a%2fb']) {
      await compare(paths, f => f('https://' + host + path))
    }
  }
  for (const raw of [null, '', undefined, {}, 'invalid', 'https:///', 'file:///tmp/path',
    'http://127.0.0.1:80', 'custom:x', new URL(other)]) {
    await compare(paths, f => f(raw))
  }
  for (const uri of [registry, other]) {
    for (let mask = 0; mask < 32; mask++) {
      const data = Object.fromEntries(fields.map((name, i) => [name, mask & (1 << i) ? values[i] : '']))
      await compare(tag, loaded(c => {
        fill(c)
        const ret = c.setCredentialsByURI(uri, data)
        return [ret, c.getCredentialsByURI(uri)]
      }))
    }
    for (const where of ['user', 'project', 'cli', undefined, 'bad']) {
      await compare(tag, loaded(c => { fill(c); return c.clearCredentialsByURI(uri, where) }))
    }
  }
  for (let i = 0; i < 128; i++) {
    await compare(tag, loaded(c => {
      if (i % 3) {
        c.set('email', 'fallback@example.invalid', 'user')
      }
      for (const [n, [key, value]] of Object.entries(fixture).entries()) {
        if (i & (1 << n)) {
          c.set(scoped(base, key), value, i % 2 ? 'cli' : 'user')
        }
      }
      return c.getCredentialsByURI(registry)
    }))
  }
  for (const data of [null, undefined, { token: 9 }, { username: 'a', password: 2 },
    { username: 2, password: 'p' }, { username: 'a', password: Buffer.from('p') }]) {
    await compare(tag, loaded(c => c.setCredentialsByURI(registry, data)))
  }
  for (const arg of [[], null, 'read', ['read', 1], ['clear', 1], ['set'], ['set', 0, 0, 0, 0, 0]]) {
    const r = await protect(tag, () => call('config.credential', arg))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-credential.jsonl', { [tag]: candidate, [paths]: nerf }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
