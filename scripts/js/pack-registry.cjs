'use strict'

const assert = require('node:assert/strict')
const { createHash } = require('node:crypto')
const { join } = require('node:path')
const { gzipSync } = require('node:zlib')
const { suite, payload, redirect, brief, sri } = require('./archive-http.cjs')
const { cache, out, reset, capture, normalize, make } = require('./archive-files.cjs')
const source = require('../../workspaces/pack-source.cjs')
const registry = require('../../workspaces/pack-registry.cjs')
const pack = require(join(process.argv[2], 'workspaces/libnpmpack'))
const candidate = async (spec, opts) => registry.build(await source.plan(spec, opts), opts)

const check = async (origin, foreign, run) => {
  const bytes = await make(pack, '1.0.0')
  const other = await make(pack, '2.0.0')
  const strong = sri('sha512', bytes)
  const weak = sri('sha1', bytes)
  const alt = sri('sha512', other)
  const shasum = createHash('sha1').update(bytes).digest('hex')
  const ok = payload(bytes)
  const wrong = payload(other)
  const zip = [200, { 'content-encoding': 'gzip' }, gzipSync(bytes)]
  const error = code => [code, {}, '{"error":"no such file"}']
  const base = { registry: origin + '/r/', packDestination: out, retry: { retries: 0 } }
  const tarball = origin + '/r/archive.tgz'
  const normal = { tarball, integrity: strong }
  const fresh = ([code, headers, body]) => [code, { ...headers, 'cache-control': 'max-age=2147483647' }, body]
  const doc = (name, dist = normal, fields = {}, extra = {}) => {
    const version = '1.0.0'
    const pkg = { name, version, dist, scripts: { prepare: 'exit 13' }, bin: './cli', ...fields }
    return [200, { 'content-type': 'application/json' }, JSON.stringify({ name,
      versions: { [version]: pkg }, 'dist-tags': { latest: version, beta: version },
      time: { [version]: '2020-10-01T00:00:00Z' }, ...extra })]
  }
  let direct = 0
  let failed = 0
  let writes = 0
  let cross = 0
  let contrasts = 0
  let protection = 0

  const execute = async (original, spec, options, replies, earliest) => {
    if (earliest === undefined) {
      reset()
      earliest = Date.now()
    }
    const opts = { ...base, packumentCache: new Map(), ...options }
    const row = await run(original, replies, () => (original ? pack : candidate)(spec, opts),
      () => ({ files: capture(), memory: [...opts.packumentCache] }))
    normalize(row.side.files, earliest, Date.now())
    return row
  }
  const compare = async (name, spec, opts, replies, code) => {
    const a = await execute(true, spec, opts, replies)
    const b = await execute(false, spec, opts, replies)
    assert.deepStrictEqual(b, a, brief({ direct, name, spec, opts, a, b }))
    assert.equal(a.error?.own.code, code)
    assert.equal(a.rest, 0)
    assert.equal(a.wire.length, replies.length)
    assert(a.wire.every(msg => msg.method === 'GET' && !msg.body))
    const file = `project/out/${name.replace(/^@/, '').replace('/', '-')}-1.0.0.tgz`
    if (code) {
      assert(!a.side.files[file])
      ++failed
    } else {
      assert.equal(a.ok.bytes, bytes.toString('base64'))
      if (opts.dryRun === false) {
        assert.deepStrictEqual(a.side.files[file], [0o100644, a.ok.bytes])
        ++writes
      }
    }
    ++direct
    return b
  }

  for (const name of ['pkg', '@s/demo']) {
    const document = doc(name)
    for (const spec of [name, name + '@1.0.0', name + '@^1', name + '@beta', 'alias@npm:' + name + '@1']) {
      for (const opts of [{}, { dryRun: false }, { dryRun: 0 }, { preferOnline: true },
        { dryRun: false, allowRemote: 'none' }, { allowRemote: 'root', allowRegistry: 'root' },
        { userAgent: 'pack', pkgid: 'alternate', headers: { 'x-demo': 'other' } },
        { forceAuth: { token: 'synthetic' } }, { npmCommand: 'pack', otp: 'synthetic' },
        { dryRun: false, ignoreScripts: true }, { fullMetadata: true }, { defaultTag: 'beta' },
        { preferOffline: true }, { before: new Date('2025-01-01T01:02:03Z') },
        { integrity: strong }, { integrity: weak }, { integrity: strong + '?x' },
        { integrity: weak + ' ' + strong }, { integrity: strong + ' ' + alt }]) {
        await compare(name, spec, opts, [document, ok])
      }
      for (const dist of [{ tarball }, { tarball, shasum }, { tarball, integrity: weak },
        { tarball, integrity: weak + ' ' + strong }, { tarball, integrity: strong + '?options' },
        { tarball: tarball + '?query=yes', integrity: strong },
        { tarball: 'https://registry.npmjs.org/r/archive.tgz', integrity: strong }]) {
        await compare(name, spec, { dryRun: false }, [doc(name, dist), ok])
      }
      await compare(name, spec, {}, [doc(name, { tarball, integrity: '123', shasum: 'invalid' }), ok])
      await compare(name, spec, {}, [error(404), document, zip])
      await compare(name, spec, {}, [document, redirect('/r/other'), ok])
      await compare(name, spec, {}, [document, wrong, ok])
      await compare(name, spec, {}, [document, wrong, wrong], 'EINTEGRITY')
      await compare(name, spec, { dryRun: false, integrity: alt }, [document], 'EINTEGRITY')
      await compare(name, spec, { allowRegistry: 'none' }, [], 'EALLOWREGISTRY')
      await compare(name, spec, {}, [document, error(404)], 'E404')
      await compare(name, spec, {}, [error(404), error(404)], 'E404')
      await compare(name, spec, {}, [error(403)], 'E403')
      await compare(name, spec, { cache, offline: true }, [], 'ENOTCACHED')
      await compare(name, spec, { cache }, [fresh(document), fresh(ok)])
    }
    for (const suffix of ['@next', '@^2', '@2.0.0']) {
      await compare(name, name + suffix, { dryRun: false }, [document], 'ETARGET')
    }
    await compare(name, name, {}, [doc(name, normal, {}, { versions: {} })], 'ENOVERSIONS')
    for (const original of [true, false]) {
      for (const dryRun of [true, false]) {
        reset()
        const start = Date.now()
        const cold = await execute(original, name, { cache, dryRun }, [fresh(document), fresh(ok)], start)
        const hot = await execute(!original, name, { cache, dryRun, offline: true }, [], start)
        assert.equal(cold.wire.length, 2)
        assert.deepStrictEqual(hot.wire, [])
        assert.equal(cold.ok.bytes, bytes.toString('base64'))
        assert.deepStrictEqual(hot.ok, cold.ok)
        assert.deepStrictEqual(hot.side.files, cold.side.files)
        assert(hot.events.every(event => event[1] === 'cache'))
        ++cross
        ++direct
      }
    }
  }

  for (const url of [foreign + '/outside', origin + '/not-r/test']) {
    const opts = { forceAuth: { token: 'synth-credential' }, otp: 'synth-otp', headers: { 'x-api-key': 'synth-key' } }
    const replies = [doc('pkg', { tarball: url }), ok]
    const a = await execute(true, 'pkg', opts, replies)
    const b = await execute(false, 'pkg', opts, replies)
    assert.deepStrictEqual(a.ok, b.ok)
    assert.equal(b.ok.bytes, bytes.toString('base64'))
    assert.deepStrictEqual(a.wire[0], b.wire[0])
    for (const secret of ['synth-key', 'synth-otp', 'synth-credential']) {
      assert(JSON.stringify(a.wire[1].headers).includes(secret))
      assert(!JSON.stringify(b.wire[1].headers).includes(secret))
    }
    contrasts++
  }
  for (const opts of [{ dryRun: false }, { cache }]) {
    const replies = [doc('pkg', { tarball, integrity: 'noHash' }), ok]
    const a = await execute(true, 'pkg', opts, replies)
    const b = await execute(false, 'pkg', opts, replies.slice(0, 1))
    assert.equal(a.ok.bytes, bytes.toString('base64'))
    assert.equal(b.error.own.code, 'EINTEGRITY')
    assert.equal(b.wire.length, 1)
    assert(!b.side.files['project/out/pkg-1.0.0.tgz'])
    contrasts++
  }
  for (const [integrity, dist, reply] of [
    [strong + ' ' + alt, normal, wrong],
    [sri('sha1', other), normal, ok],
    [strong, { tarball, integrity: sri('sha1', other) }, ok],
  ]) {
    const opts = { integrity, dryRun: false }
    const replies = [doc('pkg', dist), reply]
    const a = await execute(true, 'pkg', opts, replies)
    const b = await execute(false, 'pkg', opts, replies)
    assert.equal(a.ok.bytes, reply[2].toString('base64'))
    assert.deepStrictEqual(a.wire, b.wire)
    assert.equal(b.error.own.code, 'EINTEGRITY')
    assert(!b.side.files['project/out/pkg-1.0.0.tgz'])
    contrasts++
  }
  for (const [dist, code] of [[{}, 'EPACKUNSAFE'], [{ tarball: 'file:/outside' }, 'ERR_INVALID_URL'],
    [{ tarball: 'git+ssh://example.invalid/x' }, 'ERR_INVALID_URL'], [{ tarball, integrity: 'bad-alg' }, 'EINTEGRITY']]) {
    const row = await execute(false, 'pkg', { dryRun: false }, [doc('pkg', dist)])
    assert.equal(row.error.own.code, code)
    assert.equal(row.wire.length, 1)
    assert(!row.side.files['project/out/pkg-1.0.0.tgz'])
    ++protection
  }
  console.log(JSON.stringify({ direct, failed, writes, cross, contrasts, protection }))
}

suite('registry.jsonl', check).catch(e => { console.error(e); process.exitCode = 1 })
