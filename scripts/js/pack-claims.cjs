'use strict'

const assert = require('node:assert/strict')
const { appendFileSync } = require('node:fs')
const { join } = require('node:path')
const { createHash } = require('node:crypto')
const { sri, brief } = require('./archive-http.cjs')
const pacote = require(join(process.argv[2], 'node_modules/pacote'))
const ssri = require(join(process.argv[2], 'node_modules/ssri'))
const { merge, seal } = require('../../workspaces/pack-claims.cjs')
const { call } = require('../../workspaces/bridge.cjs')

const body = Buffer.from([0, 255, 128, 20, 33, 27, 0, 65])
const changed = Buffer.concat([body, Buffer.of(10)])
const algs = ['md5', 'sha1', 'sha224', 'sha256', 'sha384', 'sha512']
const record = (original, row) => appendFileSync('claims.jsonl', JSON.stringify({ original, row }) + '\n')

const offered = async (dist, opts) => {
  const registry = 'https://registry.example.invalid/'
  const v = { name: 'p', version: '1.0.0', dist: { ...dist, tarball: registry + 'p/-/p.tgz' } }
  const doc = { name: 'p', versions: { '1.0.0': v } }
  const packumentCache = { has: key => { assert.equal(key, 'corgi:' + registry + 'p'); return true },
    get: () => doc }
  const pkg = await pacote.manifest('p@1', { registry, packumentCache, ...opts, offline: true })
  return pkg._integrity ?? null
}

const attempt = async (original, dist, opts) => {
  let row
  try {
    const claim = original ? await offered(dist, opts) : (await merge(dist, opts)).claim
    row = { claim }
  } catch (e) {
    if (e instanceof assert.AssertionError) {
      throw e
    }
    row = { error: { name: e.name, message: e.message, code: e.code, keys: Object.keys(e), own: { ...e } } }
  }
  record(original, { dist, opts, ...row })
  return row
}

const main = async () => {
  let direct = 0
  let failed = 0
  let verified = 0
  let alternatives = 0
  let protection = 0
  const compare = async (dist, integrity, reject = false) => {
    const opts = { integrity }
    const a = await attempt(true, dist, opts)
    const b = await attempt(false, dist, opts)
    assert.deepStrictEqual(b, a, brief({ direct, dist, opts, a, b }))
    if (reject) {
      assert(a.error)
      assert(['EINTEGRITY', undefined].includes(a.error.code))
      ++failed
    } else {
      assert(!a.error)
      const state = await merge(dist, opts)
      const packet = await seal(state.input, body)
      assert.equal(packet.metadata, sri('sha512', body))
      assert.deepStrictEqual(packet.body, body)
      if (a.claim) {
        assert(ssri.checkData(body, a.claim))
        const expected = dist.integrity || (dist.shasum && ssri.fromHex(dist.shasum, 'sha1'))
        const allowed = [expected, integrity].filter(Boolean).every(claim => ssri.checkData(changed, claim))
        if (allowed) {
          const second = await seal(state.input, changed)
          assert.equal(second.metadata, sri('sha512', changed))
          assert.deepStrictEqual(second.body, changed)
          ++alternatives
        } else {
          await assert.rejects(seal(state.input, changed), { code: 'EINTEGRITY' })
        }
        // A third value is outside every advertised alternative.
        const unlisted = Buffer.concat([changed, Buffer.of(0)])
        assert(!ssri.checkData(unlisted, a.claim))
        await assert.rejects(seal(state.input, unlisted), { code: 'EINTEGRITY' })
      }
      ++verified
    }
    ++direct
  }
  await compare({}, null)
  await compare({ integrity: 'notAnIntegrity' }, null)
  const shasum = createHash('sha1').update(body).digest('hex')
  for (const alg of algs) {
    const good = sri(alg, body)
    const bad = sri(alg, changed)
    for (const incoming of [good, good + '?opts', good + ' ' + bad, bad + ' ' + good]) {
      await compare({ integrity: incoming }, null)
      await compare({ integrity: incoming, shasum: '00' }, good)
      await compare({ integrity: good }, incoming)
      await compare({ shasum }, incoming)
      await compare({}, incoming)
    }
    await compare({ integrity: '', shasum }, good)
    await compare({ integrity: bad }, good, true)
    await compare({ integrity: good }, bad, true)
    for (const other of algs.filter(s => s !== alg)) {
      const next = sri(other, body)
      const wrong = sri(other, changed)
      await compare({ integrity: good }, next)
      await compare({ integrity: good + ' ' + next }, next)
      await compare({ integrity: next }, good + ' ' + next)
      await compare({ integrity: good + ' ' + next }, next + ' ' + good)
      await compare({ integrity: bad + ' ' + next }, next + ' ' + good, true)
      await compare({ integrity: good + ' ' + wrong }, good + ' ' + next, true)
      await compare({ integrity: bad + ' ' + wrong }, next + ' ' + good, true)
      // Two non-intersecting algorithm sets can be merged before download.
      // The bytes must satisfy each side independently after download.
      const plan = await merge({ integrity: next }, { integrity: bad })
      assert.equal(plan.claim, bad + ' ' + next)
      await assert.rejects(seal(plan.input, body), { code: 'EINTEGRITY' })
      await assert.rejects(seal(plan.input, changed), { code: 'EINTEGRITY' })
      record(false, { input: plan.input, refused: [body, changed] })
      protection++
    }
    // A shared alternative authorizes the merge, not all alternatives.
    const pair = await merge({ integrity: good }, { integrity: bad + ' ' + good })
    assert(ssri.checkData(changed, pair.claim))
    await assert.rejects(seal(pair.input, changed), { code: 'EINTEGRITY' })
    record(false, { input: pair.input, refused: changed })
    protection++
  }
  const noHash = ['placeholder', '123', 'no algorithm here']
  for (const integrity of noHash) {
    await compare({ integrity, shasum: 'unused' }, null)
    for (const opts of [{ dryRun: false }, { cache: 'cache' }, { verifySignatures: true },
      { verifyAttestations: true }]) {
      const row = await attempt(false, { integrity }, opts)
      assert.equal(row.error.code, 'EINTEGRITY')
      ++protection
    }
  }
  for (const dist of [{ integrity: 'unknown-xyz' }, { integrity: 'sha512-' },
    { integrity: sri('sha1', body) + ' unsupported-X' }, { shasum: 'bad' }]) {
    const row = await attempt(false, dist, {})
    assert.equal(row.error.code, 'EINTEGRITY')
    ++protection
  }
  for (const data of [null, [], [null, null, false], ['claim', {}, true], [1, {}, true]]) {
    for (const tryRequest of [() => call('pack.merge', data), () => seal(data, body)]) {
      await assert.rejects(tryRequest(), error => ['EINTEGRITY', 'EAPIPROTOCOL'].includes(error.code))
    }
    record(false, { invalid: data })
    ++protection
  }
  console.log(JSON.stringify({ direct, failed, verified, alternatives, protection }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
