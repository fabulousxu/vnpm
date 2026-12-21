'use strict'

const assert = require('node:assert/strict')
const { join } = require('node:path')
const { sign, generateKeyPairSync } = require('node:crypto')
const { suite, payload, brief, sri } = require('./archive-http.cjs')
const { capture, reset, make, out } = require('./archive-files.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const pack = require(join(process.argv[2], 'workspaces/libnpmpack'))
const source = require('../../workspaces/pack-source.cjs')
const registry = require('../../workspaces/pack-registry.cjs')
const candidate = async (spec, opts) => registry.build(await source.plan(spec, opts), opts)

const key = keyid => {
  const { publicKey, privateKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' })
  const pemkey = publicKey.export({ type: 'spki', format: 'pem' })
  return {
    record: { keyid, expires: null, pemkey },
    object: { keyid, expires: null, pemkey: publicKey },
    issue: (id, digest) => ({ keyid,
      sig: sign('sha256', Buffer.from(id + ':' + digest), privateKey).toString('base64') }),
  }
}

const check = async (origin, foreign, run) => {
  const folder = origin + '/r/'
  const keyName = folder.replace('http:', '') + ':_keys'
  const first = key('one')
  const second = key('two')
  const version = '1.0.0'
  const bytes = await make(pack, version)
  const archive = payload(bytes)
  const tarball = folder + 'p.tgz'
  const integrity = sri('sha512', bytes)
  const weak = sri('sha1', bytes)
  const when = '2025-05-10T17:01:11.111Z'
  const future = '2025-05-10T17:01:11.112Z'
  const expired = '2025-05-10T17:01:11.110Z'
  let direct = 0
  let failed = 0
  let signed = 0
  let unsigned = 0
  let contrasts = 0
  let protection = 0

  const execute = async (original, spec, options, recipe) => {
    reset()
    const opts = { registry: folder, retry: { retries: 0 }, dryRun: false, packDestination: out,
      packumentCache: new Map(), verifySignatures: true, [keyName]: [first.record, second.record], ...options }
    return run(original, recipe, () => (original ? pack : candidate)(spec, opts),
      () => ({ memory: [...opts.packumentCache], files: capture() }))
  }
  for (const [name, spec] of [['p', 'p'], ['p', 'p@1'], ['@s/demo', '@s/demo@1.0.0'],
    ['@s/demo', 'alias@npm:@s/demo@latest']]) {
    const id = name + '@' + version
    const a = first.issue(id, integrity)
    const b = second.issue(id, integrity)
    const bad = second.issue(id, sri('sha512', Buffer.of(2)))
    const badId = first.issue('other@' + version, integrity)
    const absent = { keyid: 'absent', sig: a.sig }
    const doc = ({ signatures, fields, dist, time = when, versionKey = version }) => {
      const pkg = { name, version, dist: { tarball, integrity, signatures, ...dist }, ...fields }
      return [200, { 'content-type': 'application/json' }, JSON.stringify({
        name, versions: { [versionKey]: pkg }, 'dist-tags': { latest: versionKey },
        time: time ? { [version]: time } : {},
      })]
    }
    const target = `project/out/${name.replace(/^@/, '').replace('/', '-')}-1.0.0.tgz`
    const compare = async (options, args, code) => {
      const recipe = code ? [doc(args)] : [doc(args), archive]
      const left = await execute(true, spec, options, recipe)
      const right = await execute(false, spec, options, recipe)
      assert.deepStrictEqual(right, left, brief({ direct, spec, options, args, code, left, right }))
      assert.equal(right.rest, 0)
      assert.equal(right.error?.own.code, code)
      assert.equal(right.wire.length, recipe.length)
      const headers = right.wire[0].headers
      assert(headers.includes('application/json'))
      if (code) {
        assert(!right.side.files[target])
        failed++
      } else {
        assert.equal(right.ok.bytes, bytes.toString('base64'))
        assert.deepStrictEqual(right.side.files[target], [0o100644, right.ok.bytes])
        if (args.signatures?.length) {
          ++signed
        } else {
          ++unsigned
        }
      }
      ++direct
    }
    for (const signatures of [undefined, [], [a], [b], [a, b], [b, a], [b, b]]) {
      for (const opts of [{}, { fullMetadata: true }, { before: new Date('2026-01-01') }]) {
        await compare(opts, { signatures })
      }
    }
    await compare({ [keyName]: [first.object] }, { signatures: [a] })
    await compare({ [keyName]: [first.record, { keyid: first.record.keyid, pemkey: 'invalid' }] },
      { signatures: [a] })
    await compare({ [keyName]: [{ ...first.record, expires: expired }, first.record] },
      { signatures: [a] }, 'EEXPIREDSIGNATUREKEY')
    if (name === '@s/demo') {
      const site = foreign + '/s/'
      const options = { '@s:registry': site, [site.replace('http:', '') + ':_keys']: [first.record] }
      await compare(options, { signatures: [a] })
      await compare({ '@s:registry': site }, { signatures: [a] }, 'EMISSINGSIGNATUREKEY')
    }
    await compare({ [keyName]: [{ ...first.record, expires: future }] }, { signatures: [a] })
    await compare({}, { signatures: [first.issue(id, weak)], dist: { integrity: weak } })
    await compare({ integrity: weak }, { signatures: [first.issue(id, weak + ' ' + integrity)] })
    await compare({ [keyName]: [{ ...first.record, expires: when }] }, { signatures: [a], time: null })
    await compare({ registry: origin + '/r' }, { signatures: [a] }, 'EMISSINGSIGNATUREKEY')
    await compare({ registry: origin + '/r', [keyName.replace('/:', ':')]: [first.record] }, { signatures: [a] })
    await compare({ [keyName]: [] }, { signatures: [a] }, 'EMISSINGSIGNATUREKEY')
    await compare({ [keyName]: [second.record] }, { signatures: [a] }, 'EMISSINGSIGNATUREKEY')
    for (const expires of [expired, when, 'wrong', '2015-01-01T00:00:00Z']) {
      await compare({ [keyName]: [{ ...first.record, expires }] },
        { signatures: [a], time: expires.startsWith('2015') ? null : when }, 'EEXPIREDSIGNATUREKEY')
    }
    for (const signatures of [[bad], [badId], [a, bad], [bad, a], [bad, absent]]) {
      await compare({}, { signatures }, 'EINTEGRITYSIGNATURE')
    }
    await compare({}, { signatures: [absent, bad] }, 'EMISSINGSIGNATUREKEY')
    await compare({}, { signatures: [a], fields: { name: 'other' } }, 'EMANIFESTMISMATCH')
    await compare({}, { signatures: [a], fields: { version: '1.2.0' } }, 'EMANIFESTMISMATCH')
    await compare({}, { signatures: [a], fields: { _id: 'not-the-id' } }, 'EMANIFESTMISMATCH')
    const missing = doc({ signatures: [a], dist: { integrity: undefined } })
    const left = await execute(true, spec, {}, [missing, archive])
    const right = await execute(false, spec, {}, [missing])
    assert.equal(left.ok.bytes, bytes.toString('base64'))
    assert.equal(right.error.own.code, 'EINTEGRITY')
    assert.equal(right.wire.length, 1)
    assert(!right.side.files[target])
    contrasts++
    for (const [options, args, code] of [
      [{}, { signatures: 'invalid' }, 'EINVALIDSIGNATURE'],
      [{}, { signatures: [null] }, 'EMISSINGSIGNATUREKEY'],
      [{}, { signatures: [{}] }, 'EMISSINGSIGNATUREKEY'],
      [{}, { signatures: [{ keyid: 'one' }] }, 'EINVALIDSIGNATURE'],
      [{ [keyName]: [{ ...first.record, pemkey: 'not a key' }] }, { signatures: [a] }, 'EINVALIDSIGNATUREKEY'],
      [{}, { signatures: [a], dist: { integrity: 'sha512-a' } }, 'EINTEGRITY'],
    ]) {
      const row = await execute(false, spec, options, [doc(args)])
      assert.equal(row.error.own.code, code)
      assert.equal(row.wire.length, 1)
      assert(!row.side.files[target])
      protection++
    }
  }
  const args = ['p', version, tarball, when, [null, { integrity }, true], [], []]
  assert.equal(await call('pack.signatures', args), false)
  for (const bad of [null, ['a'], ['p', version, tarball, when, [null, {}, false], [], []]]) {
    await assert.rejects(call('pack.signatures', bad), { code: 'EAPIPROTOCOL' })
  }
  console.log(JSON.stringify({ direct, failed, signed, unsigned, contrasts, protection }))
}

suite('signatures.jsonl', check).catch(e => { console.error(e); process.exitCode = 1 })
