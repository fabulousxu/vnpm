'use strict'

const assert = require('node:assert/strict')
const { join } = require('node:path')
const { gzipSync } = require('node:zlib')
const { suite, payload, redirect, brief, sri } = require('./archive-http.cjs')
const { out, cache, reset, capture, normalize, make } = require('./archive-files.cjs')
const pack = require(join(process.argv[2], 'workspaces/libnpmpack'))
const source = require('../../workspaces/pack-source.cjs')
const remote = require('../../workspaces/pack-remote.cjs')
const { send } = require('../../workspaces/binary.cjs')
const candidate = async (spec, opts) => remote.build(await source.plan(spec, opts), opts)

const check = async (origin, foreign, run) => {
  const first = await make(pack, '1.0.0')
  const second = await make(pack, '2.0.0')
  const strong = sri('sha512', first)
  const weak = sri('sha1', first)
  const alternate = sri('sha512', second)
  const good = payload(first)
  const changed = payload(second)
  const error = [404, {}, '{"error":"missing"}']
  const zip = [200, { 'content-encoding': 'gzip' }, gzipSync(first)]
  const fresh = [200, { 'cache-control': 'max-age=2147483647' }, first]
  const target = 'project/out/s-demo-1.0.0.tgz'
  const route = '/r/tar/x.tgz'
  const url = origin + route
  const base = { registry: origin + '/r/', packDestination: out, retry: { retries: 0 } }
  const defaults = [good, good]
  let direct = 0
  let failed = 0
  let writes = 0
  let contrasts = 0
  let cross = 0
  let protection = 0
  const execute = async (original, spec, options, recipe, earliest) => {
    const opts = { ...base, ...options }
    const fn = original ? pack : candidate
    if (earliest === undefined) {
      reset()
      earliest = Date.now()
    }
    const row = await run(original, recipe, () => fn(spec, opts), capture)
    normalize(row.side, earliest, Date.now())
    return row
  }

  const compare = async (spec, options, recipe = defaults, code) => {
    const a = await execute(true, spec, options, recipe)
    const b = await execute(false, spec, options, recipe)
    assert.deepStrictEqual(b, a, brief({ direct, spec, options, a, b }))
    assert.equal(a.error?.own.code, code)
    assert.equal(a.rest, 0)
    assert.equal(a.wire.length, recipe.length)
    if (code) {
      assert(!a.side[target])
      ++failed
    } else {
      assert.equal(a.ok.bytes, first.toString('base64'))
      if (options.dryRun === false) {
        assert.deepStrictEqual(a.side[target], [0o100644, a.ok.bytes])
        ++writes
      }
    }
    ++direct
    return b
  }

  for (const name of ['', 'demo@', '@s/demo@']) {
    for (const suffix of ['', '?key=1&lang=en']) {
      const spec = name + url + suffix
      for (const extra of [{}, { dryRun: false }, { dryRun: true }, { dryRun: 0 },
        { ignoreScripts: true }, { foregroundScripts: true }, { allowFile: 'none' },
        { allowRemote: 'all' }, { preferOnline: true }, { preferOffline: true },
        { algorithms: ['sha1'] }, { defaultIntegrityAlgorithm: 'sha256' },
        { userAgent: 'fixture', pkgid: 'nearby' }]) {
        const row = await compare(spec, extra)
        assert.equal(row.ok.integrity, null)
      }
      await compare(spec, {}, [zip, zip])
      await compare(spec, { dryRun: false }, [redirect('/r/asset'), good, redirect('/r/asset'), good])
      for (const integrity of [strong, weak, strong + '?test', weak + ' ' + strong]) {
        for (const dryRun of [true, false]) {
          await compare(spec, { integrity, dryRun })
        }
      }
      await compare(spec, { allowRemote: 'none' }, [], 'EALLOWREMOTE')
      await compare(spec, { allowRemote: 'root' }, [good], 'EALLOWREMOTE')
      await compare(spec, {}, [error], 'E404')
      await compare(spec, {}, [good, error], 'E404')
      await compare(spec, { integrity: strong }, [changed, changed], 'EINTEGRITY')
      await compare(spec, { integrity: strong }, [good, changed, changed], 'EINTEGRITY')
      await compare(spec, { integrity: strong }, [good, changed, good])
      await compare(spec, { dryRun: false, packDestination: join(out, 'missing') }, defaults, 'ENOENT')
    }
  }
  for (const host of ['npmjs', 'always', new URL(foreign).host]) {
    const raw = (host === 'npmjs' ? 'https://registry.npmjs.org' : foreign) + route + '?discard=1'
    for (const spec of [raw, 'demo@' + raw]) {
      for (const integrity of [undefined, strong]) {
        const row = await compare(spec, { replaceRegistryHost: host, dryRun: false, integrity })
        assert.equal(row.ok.from, url)
        assert.equal(row.ok.resolved, url)
      }
    }
  }
  for (const integrity of [undefined, strong, weak]) {
    for (const dryRun of [true, false]) {
      const options = { cache, integrity, dryRun }
      await compare(url, options, [fresh])
      await compare(url, { ...options, preferOnline: true }, [fresh, fresh])
      await compare(url, { ...options, preferOffline: true }, [fresh])
      await compare(url, { ...options, offline: true }, [], 'ENOTCACHED')
    }
  }
  // Alternate the implementations over a shared warm disk cache. The
  // second call must make no network request, even with the server running.
  for (const integrity of [undefined, strong, weak]) {
    for (const offline of [true, false]) {
      for (const order of [[true, false], [false, true]]) {
        reset()
        const start = Date.now()
        const opts = { cache, integrity }
        const warm = await execute(order[0], url, opts, [fresh], start)
        const read = await execute(order[1], url, { ...opts, offline, preferOffline: true }, [], start)
        assert.equal(warm.wire.length, 1)
        assert.equal(warm.ok.bytes, first.toString('base64'))
        assert.deepStrictEqual(read.wire, [])
        assert.deepStrictEqual(read.ok, warm.ok)
        assert.deepStrictEqual(read.side, warm.side)
        ++cross
        ++direct
      }
    }
  }
  // Without a public integrity value, or with two allowed alternatives,
  // a second valid tarball must not be written under the first filename.
  for (const integrity of [undefined, strong + ' ' + alternate]) {
    for (const dryRun of [true, false]) {
      for (const preferOnline of [true, false]) {
        const opts = { integrity, dryRun, preferOnline }
        const a = await execute(true, url, opts, [good, changed])
        const b = await execute(false, url, opts, [good, changed])
        assert.equal(a.ok.bytes, second.toString('base64'))
        assert.equal(b.error.own.code, 'EINTEGRITY')
        assert.deepStrictEqual(b.wire, a.wire)
        assert.deepStrictEqual(b.events, a.events)
        assert.equal(a.wire.length, 2)
        assert.equal(!!a.side[target], !dryRun)
        assert(!b.side[target])
        ++contrasts
      }
    }
  }
  for (const [response, code] of [[payload(Buffer.from('bad')), 'TAR_BAD_ARCHIVE'],
    [redirect(foreign + '/outside'), 'EUNSAFEREDIRECT']]) {
    const row = await execute(false, url, { dryRun: false }, [response])
    assert.equal(row.error.own.code, code)
    assert.equal(row.wire.length, 1)
    assert(!row.side[target])
    ++protection
  }
  const receipt = await send('pack.inspect', null, first)
  assert.equal(receipt.metadata[0].name, '@s/demo')
  assert.equal(receipt.metadata[1], strong.slice(7))
  assert(!receipt.body.length)
  const proof = await send('pack.release', receipt.metadata[1], first)
  assert.deepStrictEqual(proof.body, first)
  assert.equal(proof.metadata, strong)
  await assert.rejects(send('pack.release', receipt.metadata[1], second), { code: 'EINTEGRITY' })
  console.log(JSON.stringify({ direct, failed, writes, cross, contrasts, protection }))
}

suite('download.jsonl', check).catch(e => { console.error(e); process.exitCode = 1 })
