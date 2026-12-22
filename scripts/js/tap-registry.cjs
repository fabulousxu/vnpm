'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const nock = require('nock')
const { verify } = require('../vnpm-adapter/workspaces/provider.cjs')
const { prepare } = require('../vnpm-adapter/workspaces/registry-options.cjs')
const { applyRequest } = require('../vnpm-adapter/workspaces/request.cjs')
const { receive } = require('../vnpm-adapter/workspaces/receive.cjs')
const { send, sendPrepared } = require('../vnpm-adapter/workspaces/registry.cjs')
const registry = 'https://registry.test/'
const options = { registry, retry: { retries: 0 } }
nock.disableNetConnect()
const fixture = (t, origin) => {
  const server = nock(origin)
  t.teardown(() => server.done())
  return server
}

t.test('runtime checks and malformed slots', async t => {
  const tmp = t.testdir({ file: 'x' })
  t.throws(() => verify(tmp), /digest/)
  t.throws(() => verify(resolve(tmp, 'file')), /directory/)
  fs.symlinkSync('file', resolve(tmp, 'link'))
  t.throws(() => verify(tmp), /entry/)
  const plan = { options: 0, body: [], query: { a: 1 }, spec: 'a@2', method: 'PUT', scope: 'a', reply: 'ignore' }
  t.equal(applyRequest(plan, [{}]).options.spec, 'a@2')
  const fields = [['a', ['literal', 1]], ['b', ['argument', 1]], ['c', ['option', 'x']], ['d', ['missing']]]
  const built = applyRequest({ ...plan, body: fields }, [{ x: 'foo' }, 'bar'])
  t.same(built.options.body, { a: 1, b: 'bar', c: 'foo', d: undefined })
  const search = applyRequest({ ...plan, query: fields }, [{ x: 2 }, 'q'])
  t.same(search.options.query, { a: 1, b: 'q', c: 2, d: undefined })
  const read = { options: 0, body: [], method: null, query: null, scope: null, spec: null, reply: 'json' }
  t.same(applyRequest(read, [{}]).options, {})
  t.throws(() => applyRequest({ ...plan, body: [['key', ['bad']]] }, [{}]), /Invalid request slot/)
})

t.test('credentials and query projection', async t => {
  const path = '/-/fixture'
  const key = '//registry.test/:'
  const headers = opts => prepare(path, { ...options, ...opts }).headers
  const force = forceAuth => headers({ forceAuth }).authorization
  t.equal(headers({ [key + '_authToken']: 'sample' }).authorization, 'Bearer sample')
  t.equal(force({ token: 'one' }), 'Bearer one')
  t.equal(force({ _authToken: 'two' }), 'Bearer two')
  t.equal(force({ auth: 'basic' }), 'Basic basic')
  t.equal(force({ _auth: 'basic' }), 'Basic basic')
  const secret = Buffer.from('p').toString('base64')
  for (const name of ['_password', 'password']) {
    t.equal(force({ username: 'user', [name]: secret }), 'Basic dXNlcjpw')
  }
  const home = t.testdir({ cert: 'cert', key: 'key' })
  const certfile = resolve(home, 'cert')
  const file = resolve(home, 'key')
  const tls = (cert, privateKey) => prepare(path, {
    registry, [key + 'certfile']: cert, [key + 'keyfile']: privateKey,
  }).tls
  t.same(tls(certfile, file), { cert: 'cert', key: 'key' })
  t.same(tls(file + '.absent', file), {})
  t.same(tls(file, file + '.absent'), {})
  t.throws(() => tls(home, file), { code: 'EISDIR' })
  t.equal(prepare(path, { query: 'q=test' }).url, 'https://registry.npmjs.org/-/fixture?q=test')
  const out = prepare(path, { spec: '@foo/a', '@foo:registry': registry,
    '@bad:registry': '', '@foo:token': true, otp: '124', authType: 'web',
    query: { q: 'x y', skip: undefined }, userAgent: 'fixture' })
  t.equal(out.url, registry + '-/fixture?q=x+y')
  t.equal(out.headers['npm-otp'], '124')
  t.equal(out.headers['npm-auth-type'], 'web')
  t.equal(out.headers['user-agent'], 'fixture')
  t.throws(() => prepare(path, { registry: 'http://127.1/' }), { code: 'ERR_INVALID_URL' })
})

t.test('HTTP response and failure handling', async t => {
  const mock = fixture(t, registry)
  const opts = { ...options, timeout: 5000, strictSSL: true, noProxy: 'x', maxSockets: 2 }
  for (const [body, status, code] of [['plain', 403, 'E403'], [{ message: 'text' }, 422, 'E422'],
    [{ a: 1 }, 400, 'E400'], [{ error: 'missing' }, 404, 'E404']]) {
    mock.get('/x').reply(status, body)
    await t.rejects(send('/x', { ...opts, spec: 'thing' }), { code, pkgid: 'thing' })
  }
  mock.get('/x').reply(200, 'ok', { 'npm-notice': 'check' })
  t.equal(await (await send('/x', { registry, timeout: 0 })).text(), 'ok')
  mock.put('/x').reply(200, 'true')
  t.equal(await receive({ path: '/x', reply: 'json', options: { ...opts, method: 'PUT', gzip: true,
    body: { name: 'x' } } }), true)
  for (const body of ['plain', Buffer.from('bytes')]) {
    mock.post('/x').reply(204)
    const res = await receive({ path: '/x', reply: 'ignore',
      options: { ...opts, method: 'POST', body, ignoreBody: true } })
    t.equal(res.status, 204)
  }
  mock.get('/bad').reply(403, 'forbidden')
  await t.rejects(receive({ path: '/bad', reply: 'items', options: opts }).collect(), { code: 'E403' })
  mock.get('/good').reply(200, ['ok'])
  t.same(await receive({ path: '/good', reply: 'items', options: opts }).collect(), ['ok'])
  await t.rejects(send('/x', { ...opts, offline: true }), { code: 'ENOTCACHED' })
  await t.rejects(send('/x', { ...opts, offline: true, cache: t.testdir() }), { code: 'ENOTCACHED' })
})

t.test('OTP and redirects', async t => {
  const mock = fixture(t, registry)
  const otp = () => mock.get('/otp').reply(401, '', { 'www-authenticate': 'OTP' })
  for (const otpPrompt of [null, async () => null, async () => { throw new Error('cancel') }]) {
    otp()
    await t.rejects(send('/otp', { ...options, otpPrompt }), { code: 'EOTP' })
  }
  otp()
  mock.get('/otp').matchHeader('npm-otp', '789').reply(200, 'ok')
  t.equal(await (await send('/otp', { ...options, otpPrompt: async () => '789' })).text(), 'ok')
  mock.get('/x').reply(302)
  await t.rejects(send('/x', options), { code: 'EINVALIDREDIRECT' })
  mock.get('/x').reply(302, '', { location: 'https://other.test/' })
  await t.rejects(send('/x', options), { code: 'EUNSAFEREDIRECT' })
  mock.get('/archive').reply(302, '', { location: '/wrong' })
  const plan = { ...prepare('/archive', options), fixed: true }
  await t.rejects(sendPrepared(plan, options), { code: 'EUNSAFEREDIRECT' })
  mock.get('/archive').reply(307, '', { location: '/wrong' })
  await t.rejects(sendPrepared({ ...plan, fixed: 'registry' }, options), {
    code: 'EUNSAFEREDIRECT', message: 'Unexpected registry redirect',
  })
  mock.get('/archive').reply(200, 'received')
  const completions = []
  const onReply = (...event) => completions.push(event)
  t.equal(await (await sendPrepared({ ...plan, onReply }, options)).text(), 'received')
  t.match(completions, [['http', 'fetch', /^GET 200 https:\/\/registry\.test\/archive \d+ms$/]])
  mock.post('/x').reply(303, '', { location: '/p' })
  mock.get('/p').reply(307, '', { location: '/q' })
  mock.get('/q').reply(300, 'done')
  t.equal(await (await send('/x', { ...options, method: 'POST' })).text(), 'done')
  for (const extra of [{ agent: false }, { headers: { Connection: 'close' } }]) {
    mock.get('/first').reply(302, '', { location: '/second' })
    mock.get('/second').matchHeader('connection', 'close').reply(200, 'forwarded')
    t.equal(await (await send('/first', { ...options, ...extra })).text(), 'forwarded')
  }
})

t.test('non-storable offline request, invalid body and non-canonical targets', async t => {
  const mock = fixture(t, registry)
  // At the raw provider boundary the buffer can reject or Location can
  // still be unescaped. Exercise both before minipass-fetch transforms them.
  const file = require.resolve('../vnpm-adapter/workspaces/registry.cjs')
  const provider = require('../vnpm-adapter/workspaces/provider.cjs')
  const saved = require.cache[file]
  const real = provider.fetch
  try {
    const raw = async (url, init) => {
      if (init.cache === 'only-if-cached') {
        return init.agent.addRequest()
      }
      if (url.endsWith('/persistent')) {
        return new real.Response(new provider.Minipass().end(), { url, status: 307, headers: { location: '/next' } })
      }
      if (url.endsWith('/next')) {
        return new real.Response(new provider.Minipass().end(init.headers.connection), { url, status: 200 })
      }
      if (url.endsWith('/-/org')) {
        const response = new real.Response('', { url, status: 401, statusText: 'Unauthorized' })
        response.buffer = async () => { throw new Error('broken gzip') }
        return response
      }
      return new real.Response(new provider.Minipass().end(), { url, status: 302, headers: { location: '/<>not-canonical' } })
    }
    raw.Request = real.Request
    raw.Headers = real.Headers
    delete require.cache[file]
    provider.fetch = raw
    const { send } = require(file)
    // The upstream disable-agent preload delegates to the actual selector
    // for proxy settings. This in-process provider never opens a connection.
    const persistent = { ...options, agent: {}, proxy: 'http://127.0.0.1:9' }
    t.equal(await (await send('/persistent', persistent)).text(), 'keep-alive')
    await t.rejects(send('/-/org', options), { code: 'E401', body: null, pkgid: undefined })
    await t.rejects(send('/x', options), { code: 'ERR_INVALID_URL' })
    await t.rejects(send('/no-network', { ...options, cache: t.testdir(), offline: true }),
      { code: 'ENOTCACHED' })
  } finally {
    provider.fetch = real
    require.cache[file] = saved
  }
  mock.get('/-/org').reply(401, 'broken gzip', { 'Content-Encoding': 'gzip' })
  await t.rejects(send('/-/org', options), { code: 'E401', body: Buffer.alloc(0), pkgid: undefined })
  mock.get('/x').reply(302, '', { location: '/<>not-canonical' })
  mock.get('/%3C%3Enot-canonical').reply(200, 'escaped')
  t.equal(await (await send('/x', options)).text(), 'escaped')
  await t.rejects(send('/cached', {
    ...options, offline: true, cache: t.testdir(), headers: { 'cache-control': 'no-store' },
  }), { code: 'ENOTCACHED' })
})
