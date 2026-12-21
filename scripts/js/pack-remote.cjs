'use strict'

const assert = require('node:assert/strict')
const { join } = require('node:path')
const { gzipSync } = require('node:zlib')
const { Readable } = require('node:stream')
const pacote = require(join(process.argv[2], 'node_modules/pacote'))
const remote = require('../../workspaces/pack-remote.cjs')
const source = require('../../workspaces/pack-source.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const { suite, payload, redirect, brief, sri } = require('./archive-http.cjs')

const body = Buffer.from([0, 255, 3, 2, 5, 10, 128, 127, 0])
const ok = payload(body)
const strong = sri('sha512', body)
const weak = sri('sha1', body)
const bad = sri('sha512', Buffer.from('wrong'))
const wrong = payload(Buffer.from('wrong'))
const compressed = [200, { 'content-encoding': 'gzip' }, gzipSync(body)]
const fail = code => [code, { 'content-type': 'application/json' }, '{"error":"no"}']
const authKey = url => '//' + new URL(url).host + '/r/:_authToken'

const check = async (origin, foreign, run) => {
  const url = origin + '/r/a.tgz'
  const ref = origin + '/r/'
  const other = foreign + '/x.tgz'
  const base = { registry: ref, retry: { retries: 0 }, [authKey(origin)]: 'synth-token' }
  let direct = 0
  let protection = 0
  let failed = 0
  let contrasts = 0
  const candidate = async (spec, opts, scope) => remote.fetch(await source.plan(spec, opts), opts, scope)
  const compare = async (spec, extras, recipe, code) => {
    const opts = { ...base, ...extras }
    const a = await run(true, recipe, () => pacote.tarball(spec, opts))
    const b = await run(false, recipe, () => candidate(spec, opts))
    assert.deepStrictEqual(b, a, brief({ direct, spec, extras, a, b }))
    assert.equal(a.rest, 0)
    assert.equal(a.wire.length, recipe.length)
    assert.equal(a.error?.own.code, code)
    if (code) {
      ++failed
    } else {
      assert.equal(a.ok.bytes, body.toString('base64'))
    }
    direct++
    return b
  }
  for (const prefix of ['', 'p@', '@x/y@']) {
    for (const suffix of ['', '?param=123', '?a=1&a=2', '?x=%2F']) {
      const spec = prefix + url + suffix
      for (const opts of [{}, { userAgent: 'custom', pkgid: 'id-01' }, { preferOffline: true },
        { otp: 'synthetic-123', headers: { 'x-test': 'T' } },
        { headers: { 'pacote-version': 'V', 'pacote-pkg-id': 'P', 'user-agent': 'agent' } },
        { authType: 'legacy', scope: '@x', npmSession: 'fixture', npmCommand: 'pack' },
        { forceAuth: { token: 'synthetic-only' } }, { query: { hello: 'abc', beta: true } },
        { integrity: weak }, { integrity: strong }, { integrity: weak + '?opt' },
        { integrity: weak + ' ' + strong }, { integrity: bad + ' ' + strong },
        { integrity: strong, preferOnline: true }, { defaultIntegrityAlgorithm: 'sha256' }]) {
        await compare(spec, opts, [ok])
      }
      await compare(spec, {}, [compressed])
      await compare(spec, { integrity: strong }, [compressed])
      await compare(spec, { integrity: strong }, [wrong, ok])
      await compare(spec, { integrity: strong }, [wrong, wrong], 'EINTEGRITY')
      for (const status of [400, 401, 404, 429, 500]) {
        await compare(spec, {}, [fail(status)], 'E' + status)
      }
    }
  }
  for (const host of ['npmjs', 'always', new URL(foreign).host]) {
    const raw = (host === 'npmjs' ? 'https://registry.npmjs.org' : foreign) + '/r/a.tgz?old=1'
    for (const extra of [{}, { integrity: weak }, { query: { added: 'yes' } }]) {
      await compare(raw, { ...extra, replaceRegistryHost: host }, [ok])
    }
  }
  for (const status of [301, 302, 303, 307, 308]) {
    for (const path of ['/r/next', './redir?q=1', origin + '/r/new']) {
      await compare(url, {}, [redirect(path, status), ok])
    }
    for (const target of [other, origin + '/outside']) {
      const opts = { ...base, otp: '999999' }
      const a = await run(true, [redirect(target, status), ok], () => pacote.tarball(url, opts))
      const b = await run(false, [redirect(target, status)], () => candidate(url, opts))
      assert.equal(a.wire.length, 2)
      assert.equal(a.ok.bytes, body.toString('base64'))
      assert.equal(b.wire.length, 1)
      assert.equal(b.error.own.code, 'EUNSAFEREDIRECT')
      contrasts++
    }
  }
  for (const extra of [{ agent: false }, { headers: { Connection: 'close' } }]) {
    await compare(url, extra, [redirect('/r/again'), ok])
  }
  const secrets = {
    ...base, otp: 'synth-otp', npmSession: 'synth-session', forceAuth: { token: 'synth-bearer' },
    pkgid: 'synth-id', query: { token: 'synth-query' },
    headers: { 'X-Private': 'synth-custom', Authorization: 'synth-override', cookie: 'synth-cookie' },
  }
  for (const dest of [other, origin + '/root/a.tgz', origin + '/r2/a.tgz', origin + '/r/../p.tgz']) {
    const b = await run(false, [ok], () => candidate(dest, secrets, ref))
    assert.equal(b.wire.length, 1)
    assert.equal(b.ok.bytes, body.toString('base64'))
    assert(!JSON.stringify(b.wire).includes('synth-'))
    protection++
  }
  for (const opts of [{ offline: true }, { offline: true, preferOnline: true }]) {
    const a = await run(true, [ok], () => pacote.tarball(url, opts))
    const b = await run(false, [], () => candidate(url, opts))
    assert.equal(a.wire.length, 1)
    assert.equal(a.ok.bytes, body.toString('base64'))
    assert.equal(b.wire.length, 0)
    assert.equal(b.error.own.code, 'ENOTCACHED')
    contrasts++
  }
  const reject = async (spec, opts, why) => {
    const row = await run(false, [], () => candidate(spec, opts))
    assert.deepStrictEqual(row.wire, [])
    assert.equal(row.error.own.code, why)
    protection++
  }
  await reject(url, { integrity: '123' }, 'EINTEGRITY')
  await reject(url, { defaultIntegrityAlgorithm: 'unknown' }, 'ENOTSUP')
  await reject(origin.replace('://', '://user:synthetic@') + '/a', {}, 'ERR_INVALID_URL')
  await reject(origin + '//elsewhere/a', {}, 'ERR_INVALID_URL')
  await reject(url, { allowRemote: 'none' }, 'EALLOWREMOTE')
  await assert.rejects(remote.collect(Readable.from([body, body]), 10), { code: 'EAPISIZE' })
  assert.deepStrictEqual(await remote.collect(Readable.from([body]), body.length), body)
  for (const input of [null, [], [false, url, {}], [null, url, 'wrong']]) {
    await assert.rejects(call('pack.route', input), { code: 'EAPIPROTOCOL' })
  }
  console.log(JSON.stringify({ direct, failed, contrasts, protection }))
}

suite('remote.jsonl', check).catch(e => { console.error(e); process.exitCode = 1 })
