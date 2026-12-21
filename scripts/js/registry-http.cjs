'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { createServer } = require('node:http')
const { networkInterfaces } = require('node:os')
const { openSync, closeSync, mkdtempSync, writeSync } = require('node:fs')
const { setImmediate: tick } = require('node:timers/promises')
const reference = createRequire(resolve(process.argv[2], 'package.json'))('npm-registry-fetch')
const { send } = require('../../workspaces/registry.cjs')

assert.deepStrictEqual(Object.keys(networkInterfaces()), ['lo'])
const trace = openSync('http-trace.jsonl', 'wx', 0o600)
const wire = []
const forwarded = []
let replies
const serve = async (seen, respond) => {
  const server = createServer(async (req, res) => {
    const chunks = []
    for await (const chunk of req) {
      chunks.push(chunk)
    }
    seen.push({ method: req.method, url: req.url, headers: req.headers, body: Buffer.concat(chunks) })
    const [code, headers, body] = respond()
    if (code === 0) {
      res.destroy()
      return
    }
    res.writeHead(code, { date: 'Mon, 10 Jun 2024 08:00:00 GMT', ...headers })
    res.end(body)
  })
  await new Promise(ready => server.listen(0, '127.0.0.1', ready))
  return { server, url: 'http://127.0.0.1:' + server.address().port }
}
const errorData = error => ({
  name: error.name, message: error.message, prototype: error.constructor.name, own: { ...error },
})
const normalize = events => events.map(args => args[0] === 'http' ? args.map((item, idx) =>
  idx === 2 && typeof item === 'string' ? item.replace(/ \d+ms(?= |$)/, ' {elapsed}ms') : item) : args)
const ok = [200, { 'npm-notice': 'fixture ok' }, '{"ok":true}']
const next = status => [status, { location: '/test/next' }, '']
const otp = [401, { 'www-authenticate': 'Basic, OTP' }, '']
const path = '/-/org/example/user'
const run = async (fn, opts, recipe, action = 'json') => {
  wire.length = 0
  replies = [...recipe]
  const events = []
  const onLog = (...args) => events.push(args)
  process.on('log', onLog)
  let value
  try {
    const res = await fn(path, opts)
    if (action === 'json') {
      value = await res.json()
    } else if (action === 'text') {
      value = await res.text()
    } else {
      assert(opts.ignoreBody)
    }
  } catch (error) {
    value = errorData(error)
  } finally {
    await tick()
    process.removeListener('log', onLog)
  }
  const raw = { value, requests: [...wire], events, remaining: replies.length }
  writeSync(trace, JSON.stringify({ original: fn === reference, ...raw }) + '\n')
  return { ...raw, events: normalize(events) }
}

async function check (origin, foreign) {
  const registry = origin + '/test/'
  const key = '//' + new URL(origin).host + '/test/:_authToken'
  const options = { registry, [key]: 'synthetic-only', otp: '456789', retry: { retries: 0 } }
  let direct = 0
  let protection = 0
  const compare = async (opts, recipe, action, expected = recipe.length) => {
    const full = { ...options, ...opts }
    const left = await run(reference, full, recipe, action)
    const right = await run(send, full, recipe, action)
    assert.equal(left.requests.length, expected)
    assert.deepStrictEqual(right, left, 'case ' + direct + '\n' + require('node:util')
      .inspect({ opts, recipe, left, right }, { depth: 6 }))
    ++direct
    return left.value
  }
  const obj = { user: '@a', role: 'owner', description: '测试' }
  for (const method of ['GET', 'PUT', 'DELETE', 'POST', 'PATCH']) {
    const base = { method, body: method === 'GET' ? undefined : obj }
    for (const reply of [ok, [200, {}, 'not JSON'], [200, {}, '[]'], [400, {}, 'invalid'],
      [401, {}, '{"message":"missing"}'], [401, {}, 'one-time pass'], otp,
      [401, { 'www-authenticate': 'Basic, OTP, IPAddress' }, ''],
      [401, { 'www-authenticate': 'Bearer' }, 'one-time pass'], [403, {}, '{"error":"permission"}'],
      [404, {}, '{}'], [422, {}, '{"detail":"info"}'], [429, {}, '{"message":"slow"}'],
      [500, {}, ''], [503, { 'npm-notice': 'pause' }, '{"error":"later"}']]) {
      await compare(base, [reply])
    }
    for (const status of [301, 302, 303, 307, 308]) {
      await compare(base, [next(status), ok])
    }
    await compare(base, [[302, {}, '']])
    await compare({ ...base, otpPrompt: async () => '123456' }, [otp, ok])
  }
  for (const body of [obj, '{}', Buffer.from('body'), null]) {
    await compare({ method: 'PUT', body, headers: { 'X-Fixture': 'one' } }, [ok])
    if (body) {
      await compare({ method: 'POST', body, gzip: true }, [ok])
    }
  }
  for (const method of ['POST', 'DELETE']) {
    await compare({ method, body: obj, ignoreBody: true }, [[204, {}, '']], 'ignore')
  }
  const retry = { retries: 1, minTimeout: 1, maxTimeout: 1, factor: 1 }
  for (const status of [408, 420, 429, 503]) {
    await compare({ retry }, [[status, {}, ''], ok])
  }
  for (const answer of ['123456', null, new Error('cancel')]) {
    const otpPrompt = async () => {
      if (answer instanceof Error) {
        throw answer
      }
      return answer
    }
    const recipe = typeof answer === 'string' ? [otp, ok] : [otp]
    await compare({ otpPrompt, method: 'PUT', body: obj }, recipe)
  }
  await compare({}, [[200, { 'npm-notice': 'delay 123ms' }, ok[2]]])
  await compare({}, [[0, {}, '']])
  await compare({}, [[304, {}, '']], 'text')
  await compare({}, [[300, { location: '/ignored' }, 'unselected']], 'text')
  for (const fn of [false, true]) {
    let count = 0
    const runPrompt = async () => {
      if (count++ === 0) {
        return '112233'
      }
      if (!fn) {
        throw new Error('aborted')
      }
      return '445566'
    }
    const responses = fn ? [otp, otp, ok] : [otp, otp]
    const opts = { ...options, otpPrompt: runPrompt }
    const left = await run(reference, opts, responses)
    assert.equal(count, 2)
    count = 0
    const right = await run(send, opts, responses)
    assert.equal(count, 2)
    assert.deepStrictEqual(right, left)
    assert.equal(right.requests.length, responses.length)
    ++direct
  }
  const redirectChain = Array.from({ length: 21 }, () => next(307))
  await compare({}, redirectChain)
  const headers = { 'cache-control': 'max-age=7200', etag: '"example"' }
  const cache = mkdtempSync(resolve('registry-cache-'))
  await compare({ cache, offline: true }, [])
  const leftOnline = await run(reference, { ...options, cache }, [[200, headers, ok[2]]])
  const read = { ...options, cache, offline: true }
  const rightOffline = await run(send, read, [])
  assert.deepEqual(leftOnline.value, { ok: true })
  assert.deepEqual(rightOffline.value, leftOnline.value)
  assert.equal(rightOffline.requests.length, 0)
  const cache2 = mkdtempSync(resolve('registry-cache-'))
  const rightOnline = await run(send, { ...options, cache: cache2 }, [[200, headers, ok[2]]])
  const leftOffline = await run(reference, { ...read, cache: cache2 }, [])
  assert.deepStrictEqual(leftOnline, rightOnline)
  assert.deepStrictEqual(leftOffline, rightOffline)
  direct += 2

  for (const method of ['GET', 'POST', 'PUT', 'DELETE']) {
    const opts = { ...options, method, body: method === 'GET' ? undefined : obj }
    await compare(opts, [[307, { location: '../../outside' }, ''], ok])
    for (const location of [foreign + '/test/moved', origin + '/outside', '../../outside', '../../../../outside',
      '/test/%2e%2e/away',
      '/test/area/private']) {
      const sensitive = { ...opts, [key.replace('/test/', '/test/area/')]: 'another',
        [key.replace('/test/', '/test/-/outside')]: 'separate' }
      const recipe = [[307, { location }, ''], ok]
      const blocked = await run(send, sensitive, recipe)
      assert.equal(blocked.value.own.code, 'EUNSAFEREDIRECT')
      assert.equal(blocked.requests.length, 1)
      assert.equal(forwarded.length, 0)
      ++protection
    }
    for (const config of [{}, { cache: cache2, headers: { 'cache-control': 'no-store' } }]) {
      const blocked = await run(send, { ...opts, ...config, offline: true }, [])
      assert.equal(blocked.value.own.code, 'ENOTCACHED')
      assert.equal(blocked.requests.length, 0)
      ++protection
    }
  }
  return { direct, protection }
}

async function main () {
  const primary = await serve(wire, () => replies.shift() || [599, {}, 'unplanned'])
  const other = await serve(forwarded, () => ok)
  try {
    const counts = await check(primary.url, other.url)
    process.stdout.write(JSON.stringify(counts))
  } finally {
    primary.server.close()
    other.server.close()
    closeSync(trace)
  }
}
main().catch(error => {
  console.error(error)
  process.exitCode = 1
})
