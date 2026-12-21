'use strict'

const assert = require('node:assert/strict')
const { join } = require('node:path')
const { gzipSync } = require('node:zlib')
const { suite, redirect, brief } = require('./archive-http.cjs')
const { cache, reset, capture, normalize } = require('./archive-files.cjs')
const pacote = require(join(process.argv[2], 'node_modules/pacote'))
const source = require('../../workspaces/pack-source.cjs')
const { request, read } = require('../../workspaces/packument.cjs')

const candidate = async (spec, opts) => read(await request(await source.plan(spec, opts), opts, false), opts)

const check = async (origin, foreign, run) => {
  let direct = 0
  let failed = 0
  let contrasts = 0
  let cross = 0
  let protection = 0
  const base = { registry: origin + '/r/', retry: { retries: 0 }, _isRoot: true }
  const body = { name: 'demo', versions: {}, 'dist-tags': {}, text: '标记' }
  const raw = JSON.stringify(body)
  const ok = [200, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(raw) }, raw]
  const zip = [200, { 'content-encoding': 'gzip' }, gzipSync(raw)]
  const fresh = [200, { ...ok[1], 'cache-control': 'max-age=2147483647' }, raw]
  const invalid = [200, {}, 'not JSON']
  const missing = [404, {}, '{"error":"missing"}']
  const denied = [403, {}, '{"message":"restricted"}']
  const execute = async (original, spec, options, replies, mode = 'empty', earliest) => {
    if (earliest === undefined) {
      reset()
      earliest = Date.now()
    }
    const events = []
    const backing = new Map()
    const seed = { name: 'cached', text: 'pre-existing' }
    const packumentCache = {
      has: key => {
        events.push(['has', key])
        if (mode === 'hit' || mode === 'promise') {
          backing.set(key, mode === 'hit' ? seed : Promise.resolve(seed))
        }
        return backing.has(key)
      },
      get: key => {
        events.push(['get', key])
        return backing.get(key)
      },
      delete: key => {
        events.push(['delete', key])
        const result = backing.delete(key)
        if (mode === 'race') {
          backing.set(key, seed)
        }
        return result
      },
      set: (key, value) => {
        events.push(['set', key, value])
        backing.set(key, value)
      },
    }
    const opts = { ...base, packumentCache, ...options }
    const row = await run(original, replies, async () => {
      const result = await (original ? pacote.packument : candidate)(spec, opts)
      if (opts.packumentCache) {
        const [stored] = backing.values()
        assert.equal(result, await stored)
      }
      return Buffer.from(JSON.stringify(result))
    }, () => ({ events, files: capture() }))
    normalize(row.side.files, earliest, Date.now())
    return row
  }

  const compare = async (spec, opts, replies, code, mode) => {
    const a = await execute(true, spec, opts, replies, mode)
    const b = await execute(false, spec, opts, replies, mode)
    assert.deepStrictEqual(b, a, brief({ direct, spec, opts, a, b }))
    assert.equal(a.error?.own.code, code)
    assert.equal(a.rest, 0)
    assert.equal(a.wire.length, replies.length)
    if (code || (typeof opts.before === 'string' && !opts.npmCliConfig)) {
      if (!code) {
        assert.equal(a.wire.length, 0)
        assert.equal(a.error.name, 'TypeError')
        assert.equal(a.error.message, 'this.before.toISOString is not a function')
      }
      ++failed
    } else {
      assert(a.ok.bytes)
    }
    ++direct
    return b
  }

  for (const spec of ['demo', 'demo@', 'demo@^1', 'demo@latest', 'demo@1.0.0', '@s/demo',
    '@s/demo@next', 'p@npm:demo@2', 'alias@npm:@s/demo@^1']) {
    for (const opts of [{}, { fullMetadata: false }, { fullMetadata: true },
      { before: new Date('2024-01-02T03:04:05Z') }, { before: '2024-01-01', npmCliConfig: [] },
      { userAgent: 'package-test', npmCommand: 'pack', pkgid: 'foo' }, { integrity: 'sha1-no' },
      { headers: { 'pacote-version': 'custom', accept: 'deprecated', test: 'yes' } },
      { allowRegistry: 'root', allowRemote: 'none' }, { packumentCache: null },
      { preferOffline: true }, { preferOnline: true }, { registry: origin + '/r///' },
      { scope: 's', '@s:registry': foreign + '/scope' }, { '@s:registry': foreign + '/group/' },
      { query: { x: 42, y: true } }, { cache }, { forceAuth: { token: 'synthetic' } }]) {
      const row = await compare(spec, opts, [ok])
      const parsed = JSON.parse(Buffer.from(row.ok.bytes, 'base64'))
      assert.deepStrictEqual(parsed, { ...body, _contentLength: Buffer.byteLength(raw) })
    }
    await compare(spec, {}, [zip])
    await compare(spec, {}, [redirect('/r/next'), ok])
    await compare(spec, {}, [missing, ok])
    await compare(spec, {}, [missing, denied], 'E403')
    await compare(spec, {}, [missing, missing], 'E404')
    await compare(spec, { fullMetadata: true }, [missing], 'E404')
    await compare(spec, { before: new Date('2024-01-01') }, [missing], 'E404')
    await compare(spec, { before: '2024-01-01', npmCliConfig: [] }, [missing], 'E404')
    await compare(spec, { before: '2024-01-01' }, [])
    await compare(spec, { allowRegistry: 'none' }, [], 'EALLOWREGISTRY')
    await compare(spec, {}, [invalid], 'FETCH_ERROR')
    await compare(spec, {}, [missing, invalid], 'FETCH_ERROR')
    await compare(spec, { cache, offline: true }, [], 'ENOTCACHED')
    await compare(spec, {}, [], undefined, 'hit')
    await compare(spec, { before: new Date(0) }, [], undefined, 'promise')
    await compare(spec, { offline: true }, [], undefined, 'hit')
    await compare(spec, {}, [missing], undefined, 'race')
  }
  for (const spec of ['demo', '@s/demo']) {
    const key = origin.replace('http:', '') + '/r/:_authToken'
    const token = 'synthetic'
    for (const opts of [{ [key]: token }, { [key]: token, '@s:registry': foreign + '/scope/' },
      { otp: token, npmSession: '123456', authType: 'web' }, { cache, preferOffline: true }]) {
      for (const replies of [[ok], [missing, ok], [redirect('/r/other'), ok]]) {
        if (opts['@s:registry'] && spec.startsWith('@') && replies[0][0] === 302) {
          replies[0] = redirect('/scope/other')
        }
        const actual = await compare(spec, opts, replies)
        for (const req of actual.wire) {
          assert.equal(req.method, 'GET')
          assert.equal(req.body, '')
          if (opts[key]) {
            assert.equal(req.headers.includes('Bearer ' + token), req.label === 'origin')
          }
        }
      }
    }
  }
  for (const original of [true, false]) {
    for (const spec of ['demo', '@s/demo']) {
      for (const fullMetadata of [true, false]) {
        reset()
        const earliest = Date.now()
        const first = await execute(original, spec, { cache, fullMetadata }, [fresh], 'empty', earliest)
        const second = await execute(!original, spec, { cache, fullMetadata, offline: true }, [], 'empty', earliest)
        assert.equal(first.wire.length, 1)
        assert.deepStrictEqual(second.wire, [])
        assert(first.ok)
        assert.deepStrictEqual(first.ok, second.ok)
        assert.deepStrictEqual(first.side, second.side)
        assert.equal(second.events[0][1], 'cache')
        cross += 2
        direct++
      }
    }
  }
  for (const spec of ['demo', '@s/demo']) {
    const a = await execute(true, spec, { offline: true }, [ok])
    const b = await execute(false, spec, { offline: true }, [])
    assert(a.ok)
    assert.equal(a.wire.length, 1)
    assert.equal(b.error.own.code, 'ENOTCACHED')
    assert.deepStrictEqual(b.wire, [])
    ++contrasts
    for (const url of [foreign + '/r/p', origin + '/outside']) {
      const row = await execute(false, spec, { otp: 'synthetic' }, [redirect(url)])
      assert.equal(row.wire.length, 1)
      assert.equal(row.error.own.code, 'EUNSAFEREDIRECT')
      protection++
    }
    for (const registry of [origin + '/path?x=y', origin + '/path#x', 'file:/opt/test']) {
      const row = await execute(false, spec, { registry }, [])
      assert.deepStrictEqual(row.wire, [])
      assert.equal(row.error.own.code, 'ERR_INVALID_URL')
      protection++
    }
  }
  console.log(JSON.stringify({ direct, failed, cross, contrasts, protection }))
}

suite('packument.jsonl', check).catch(e => { console.error(e); process.exitCode = 1 })
