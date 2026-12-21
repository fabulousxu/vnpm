'use strict'

const assert = require('node:assert/strict')
const { resolve, join } = require('node:path')
const { createRequire } = require('node:module')
const { writeFileSync } = require('node:fs')
const child = require('node:child_process')
const local = createRequire(resolve(process.argv[2], 'package.json'))
const { Response } = local('minipass-fetch')
const { Minipass } = local('minipass')

const spawn = child.spawnSync
let frames = 0
const secret = 'synthetic-marker-84a'
const password = Buffer.from(secret + ' 密').toString('base64')
child.spawnSync = (program, args, options) => {
  assert.deepEqual(args, [])
  const input = options.input.toString()
  for (const marker of [secret, password]) {
    assert(!input.includes(marker))
    assert(!JSON.stringify(options.env).includes(marker))
  }
  frames++
  return spawn(program, args, options)
}

const { prepare } = require('../../workspaces/registry-options.cjs')
let sent
const mock = async (url, opts) => {
  const { method, headers, cache, cert, key } = opts
  sent = { url, method, headers, cache, cert, key }
  return new Response(new Minipass().end('{}'), { url, status: 200 })
}
const id = local.resolve('make-fetch-happen')
require.cache[id] = { id, exports: mock, loaded: true }
const reference = local('npm-registry-fetch')
const root = 'https://host.example.test'
const path = '/-/org/my%2Forg/user'
const registry = root + '/nested/'
const home = process.cwd()
const certfile = join(home, 'client.crt')
const keyfile = join(home, 'client.key')
writeFileSync(certfile, secret + ' certificate')
writeFileSync(keyfile, secret + ' key')
const prefix = '//host.example.test'
const extra = { scope: 's', authType: 'web', npmCommand: 'org', npmSession: 'test',
  userAgent: 'custom', headers: { 'x-custom': 'yes' }, otp: secret, query: { q: 'x/ y', foo: undefined } }

let count = 0
let refusals = 0
const compare = async (endpoint, options) => {
  sent = null
  const res = await reference(endpoint, options)
  await res.text()
  const r = prepare(endpoint, options)
  const actual = { url: r.url, method: r.method, headers: r.headers, cache: r.mode,
    cert: r.tls.cert || options.cert, key: r.tls.key || options.key }
  assert.deepStrictEqual(actual, sent, 'case ' + count + '\n' +
    require('node:util').inspect({ endpoint, options, actual, sent }, { depth: 4 }))
  if (r.mode === 'only-if-cached' && !(options.cache && ['GET', 'HEAD'].includes(r.method))) {
    assert.equal(r.permit, false)
    refusals++
  } else {
    assert.equal(r.permit, true)
  }
  count++
}

const run = async () => {
  for (const suffix of ['', '/', '/nested', '/nested/', '/nested/-', '/nested/-/org/',
    '/nested/-/org/my%2Forg/user', '/nested/-/org/my', '/nested/-/org/my%2Forg/user/', '/neighbor/']) {
    for (const values of [{ _authToken: secret }, { _auth: password },
      { username: 'alice', _password: password }, { _password: password }, { username: secret },
      { username: 'alice', _password: password, _auth: secret }, { _authToken: secret, _auth: password },
      { certfile, keyfile }, { certfile, keyfile, _authToken: secret }, { certfile, keyfile: keyfile + '.gone' }]) {
      const fields = Object.fromEntries(Object.entries(values).map(([k, v]) => [prefix + suffix + ':' + k, v]))
      for (const defaults of [{}, { [prefix + '/:_authToken']: 'outer' }]) {
        for (const opts of [{}, extra]) {
          await compare(path, { registry, ...defaults, ...fields, ...opts })
        }
      }
    }
  }
  for (const forceAuth of [{}, { token: secret }, { _authToken: secret, _auth: password },
    { auth: secret }, { username: 'u', password }, { certfile, keyfile }]) {
    await compare(path, { registry, [prefix + '/:_authToken']: 'ignored', forceAuth, ...extra })
  }
  for (const spec of ['', '@scope/foo', '@team/foo@2', 'p@1']) {
    for (const scope of ['', 'team', '@team', '@other']) {
      for (const query of [{}, 'foo=a&foo=b', { 'ä': 'hello there!', list: [1, 2], bar: null }]) {
        await compare(path, { scope, spec, query, registry, '@scope:registry': 'https://scope.test/',
          '@team:registry': 'https://team.test/', '//team.test/:_authToken': secret })
      }
    }
  }
  for (const method of ['GET', 'HEAD', 'PUT', 'POST', 'PATCH', 'DELETE']) {
    for (const cache of [undefined, home]) {
      for (const flags of [{}, { offline: true }, { preferOnline: true }, { preferOffline: true },
        { offline: true, preferOnline: true }, { preferOffline: true, preferOnline: true }]) {
        await compare(path, { method, cache, ...flags })
      }
    }
  }
  for (const address of ['https://user:password@a.test/', 'https://x.test/#fragment',
    'https://a.test/my?redirect=', 'bad-url', 'https://127.1/v', 'file:///tmp/']) {
    assert.throws(() => prepare(path, { registry: address }), { code: 'ERR_INVALID_URL' })
  }
  assert.throws(() => prepare('/../secret', { registry }), { code: 'ERR_INVALID_URL' })
  assert.throws(() => prepare(path, { method: 'TRACE' }), { code: 'EINVALIDMETHOD' })
  assert.throws(() => prepare(path, { forceAuth: { certfile: home, keyfile } }), { code: 'EISDIR' })
  process.stdout.write(JSON.stringify({ count, refusals, frames }))
}
run().catch(error => {
  console.error(error)
  process.exitCode = 1
})
