'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { join, resolve } = require('node:path')
const { suite, brief, sri, payload } = require('./archive-http.cjs')
const { capture, reset, out } = require('./archive-files.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const source = require('../../workspaces/pack-source.cjs')
const registry = require('../../workspaces/pack-registry.cjs')
const npm = process.argv[2]
const pack = require(join(npm, 'workspaces/libnpmpack'))
const pacote = require(join(npm, 'node_modules/pacote'))
const read = path => JSON.parse(fs.readFileSync(path))
const fixture = read('fixture.json')
const keys = fixture.keys.filter(k => k.keyUsage === 'npm:signatures').map(k => ({
  keyid: k.keyId,
  pemkey: '-----BEGIN PUBLIC KEY-----\n' + k.publicKey.rawBytes + '\n-----END PUBLIC KEY-----',
  expires: k.publicKey.validFor.end,
}))
const cache = resolve('home/.npm/_tuf')
const seed = (path = cache) => {
  for (const [name, text] of Object.entries(fixture.repository)) {
    const root = join(path, 'tuf-repo-cdn.sigstore.dev')
    fs.mkdirSync(join(root, 'targets'), { recursive: true })
    fs.writeFileSync(join(root, name), text)
  }
}
const bundles = name => read(join(npm, 'test/fixtures/sigstore', name + '-attestations.json'))
const json = (doc, status = 200) => [status, { 'content-type': 'application/json' }, JSON.stringify(doc)]
const mutate = (data, fn) => {
  const copy = structuredClone(data)
  fn(copy.attestations)
  return copy
}

const check = async (origin, foreign, run) => {
  let direct = 0
  let failed = 0
  let verified = 0
  let contrasts = 0
  let protection = 0
  for (const name of ['sigstore', 'tuf-js']) {
    const folder = origin + '/r/'
    const keyName = folder.replace('http:', '') + ':_keys'
    const version = '1.0.0'
    const spec = name + '@' + version
    const id = '/r/-/npm/v1/attestations/' + spec
    const url = foreign + id + '?ignored=1#test'
    const tarball = folder + 'pkg.tgz'
    const valid = bundles('valid-' + name)
    const { integrity, signatures } = fixture.dist[name]
    const doc = dist => json({
      name, 'dist-tags': { latest: version }, time: { [version]: '2023-02-09T20:11:40.000Z' },
      versions: { [version]: { name, version, dist: { tarball, integrity, signatures, attestations: { url }, ...dist } } },
    })
    const execute = async (original, { wanted = spec, opts, dist, init, packFile }, recipe) => {
      reset()
      if (init) {
        init()
      } else {
        seed(opts?.tufCache)
      }
      const memo = new Map()
      const options = { registry: folder, retry: { retries: 0 }, dryRun: false, packDestination: out,
        packumentCache: memo, verifyAttestations: true, [keyName]: keys, ...opts }
      return run(original, [doc(dist), ...recipe], async () => {
        const entry = original ? null : await source.plan(wanted, options)
        if (packFile) {
          return original ? pack(wanted, options) : registry.build(entry, options)
        }
        const item = original ? await pacote.manifest(wanted, options) :
          (await registry.manifest(entry, options)).pkg
        return Buffer.from(JSON.stringify({ item, keys: Object.keys(item),
          same: item._attestations === item.dist.attestations }))
      }, () => ({ memory: [...memo], files: capture() }))
    }
    const compare = async (args, recipe, code) => {
      const left = await execute(true, args, recipe)
      const right = await execute(false, args, recipe)
      assert.deepStrictEqual(right, left, brief({ direct, name, code, left: left.error, right: right.error }))
      assert.equal(right.rest, 0)
      assert.equal(right.error?.own.code, code, brief({ direct, code, error: right.error }))
      assert.equal(right.wire.length, recipe.length + 1)
      assert(!right.wire.some(item => item.label === 'foreign'))
      if (recipe.length) {
        assert.equal(right.wire[1].url, id)
        assert.equal(right.wire[1].method, 'GET')
      }
      if (code) {
        failed++
      } else {
        const item = JSON.parse(Buffer.from(right.ok.bytes, 'base64'))
        assert.equal(item.same, true)
        if (recipe.length) {
          assert.deepStrictEqual(item.item._attestationBundles, JSON.parse(recipe[0][2]).attestations)
          verified++
        }
      }
      assert(!right.side.files['project/out/' + name + '-1.0.0.tgz'])
      direct++
    }
    const both = json(valid)
    const left = json({ attestations: [valid.attestations[0]] })
    const right = json({ attestations: [valid.attestations[1]] })
    for (const opts of [{}, { fullMetadata: true }, { verifySignatures: true },
      { headers: { 'x-test': 'retained' }, [folder.slice(5) + ':_authToken']: 'synthetic' },
      { tufCache: resolve('home/.other/cache') }]) {
      for (const data of [left, right, both]) {
        await compare({ opts }, [data])
      }
    }
    for (const opts of [{ [keyName]: [] }, { [keyName]: null }]) {
      await compare({ opts }, [left])
      await compare({ opts }, [right], 'EMISSINGSIGNATUREKEY')
      await compare({ opts }, [both], 'EMISSINGSIGNATUREKEY')
    }
    for (const wanted of [name, name + '@^1', name + '@latest', name + '@v1.0.0', name + '@1.0']) {
      await compare({ wanted }, [both], 'EATTESTATIONSUBJECT')
    }
    await compare({ wanted: 'alias@npm:' + spec }, [both])
    await compare({ opts: { verifyAttestations: false } }, [])
    await compare({ dist: { attestations: undefined } }, [])
    await compare({ dist: { integrity: sri('sha512', Buffer.of(3)) } }, [both], 'EATTESTATIONSUBJECT')
    await compare({}, [json({ error: 'not here' }, 404)], 'E404')
    await compare({ packFile: true }, [both, json({ error: 'not here' }, 404)], 'E404')
    await compare({ packFile: true }, [both, payload(Buffer.alloc(119, 1)), payload(Buffer.alloc(119, 2))],
      'EINTEGRITY')
    for (const entry of [0, 1]) {
      const broken = mutate(valid, list => {
        const section = list[entry].bundle.dsseEnvelope.signatures[0]
        const bytes = Buffer.from(section.sig, 'base64')
        bytes[bytes.length - 1] ^= 1
        section.sig = bytes.toString('base64')
      })
      await compare({}, [json(broken)], 'EATTESTATIONVERIFY')
      await compare({ packFile: true }, [json(broken)], 'EATTESTATIONVERIFY')
      const altered = mutate(valid, list => {
        const dsse = list[entry].bundle.dsseEnvelope
        const statement = JSON.parse(Buffer.from(dsse.payload, 'base64'))
        statement.subject[0].name += '0'
        dsse.payload = Buffer.from(JSON.stringify(statement)).toString('base64')
      })
      await compare({}, [json(altered)], 'EATTESTATIONSUBJECT')
    }
    const keyed = valid.attestations[1]
    const boundary = Number(keyed.bundle.verificationMaterial.tlogEntries[0].integratedTime) * 1000
    for (const offset of [-1, 0, 1]) {
      const list = keys.map(key => ({ ...key, expires: new Date(boundary + offset).toISOString() }))
      await compare({ opts: { [keyName]: [...list, ...keys] } }, [both],
        offset > 0 ? undefined : 'EEXPIREDSIGNATUREKEY')
    }
    await compare({}, [json(mutate(valid, list => {
      const changed = structuredClone(keyed)
      changed.bundle.dsseEnvelope.signatures[0].keyid += ':unknown'
      list.push(changed)
    }))], 'EMISSINGSIGNATUREKEY')
    await compare({ opts: { verifySignatures: true, [keyName]: [] } }, [], 'EMISSINGSIGNATUREKEY')
    const wrong = mutate(valid, list => { list[1].predicateType += '0' })
    for (const [args, recipe, expected] of [
      [{}, [json({ attestations: [] })], 'EATTESTATIONSUBJECT'],
      [{}, [json(wrong)], 'EATTESTATIONSUBJECT'],
      [{ dist: { integrity: undefined } }, [], 'EINTEGRITY'],
      [{ dist: { attestations: { url: origin + '/unrelated' } } }, [both], 'EUNSAFEURL'],
      [{ dist: { attestations: { url: foreign + '/-/npm/v1/attestations/' + spec } } }, [both], 'EUNSAFEURL'],
      [{ opts: { strictSSL: false } }, [both], 'EUNSAFEURL'],
    ]) {
      const a = await execute(true, args, recipe)
      const b = await execute(false, args, recipe)
      assert(a.ok, brief(a.error))
      assert.equal(a.rest, 0)
      assert.equal(b.error.own.code, expected)
      assert.equal(b.wire.length, expected === 'EATTESTATIONSUBJECT' ? 2 : 1)
      assert(!b.side.files['project/out/' + name + '-1.0.0.tgz'])
      contrasts++
    }
    const outside = resolve('project/cache')
    const linked = () => {
      seed(outside)
      fs.mkdirSync(resolve('home/.npm'))
      fs.symlinkSync(outside, cache)
    }
    const hard = () => {
      seed()
      fs.linkSync(join(cache, 'tuf-repo-cdn.sigstore.dev/root.json'), resolve('project/root-copy'))
    }
    for (const [args, recipe, expected] of [
      [{ opts: { tufCache: outside } }, [both], 'ETUFCACHE'],
      [{ init: linked }, [both], 'ETUFCACHE'],
      [{ init: hard }, [both], 'ETUFCACHE'],
      [{}, [json({})], 'EATTESTATIONSUBJECT'],
      [{}, [json({ attestations: [{}] })], 'EATTESTATIONSUBJECT'],
      [{}, [json(mutate(valid, list => { list[0].bundle.dsseEnvelope.signatures.push({}) }))],
        'EATTESTATIONSUBJECT'],
      [{}, [json(mutate(valid, list => { list[1].bundle.dsseEnvelope.payload = 'QQ==' }))], 'EATTESTATIONSUBJECT'],
      [{ dist: { attestations: { url: '/relative' } } }, [], 'EUNSAFEURL'],
      [{ dist: { attestations: { url: origin + '/r/-/npm/v1/attestations/' } } }, [], 'EUNSAFEURL'],
    ]) {
      const b = await execute(false, { ...args, packFile: true }, recipe)
      assert.equal(b.error?.own.code, expected, brief(b.error))
      assert.equal(b.rest, 0)
      assert.equal(b.wire.length, 1 + recipe.length)
      assert(!b.side.files['project/out/' + name + '-1.0.0.tgz'])
      protection++
    }
    const subject = [name, version, tarball, version, [null, { integrity }, true], { url }]
    const args = [subject, { attestations: [valid.attestations[0]] }, [], cache, true]
    reset()
    await assert.rejects(call('pack.attestations', args), { code: 'ENOTCACHED' })
    reset()
    seed()
    assert.equal(await call('pack.attestations', args), true)
    const target = join(cache, 'tuf-repo-cdn.sigstore.dev/targets/trusted_root.json')
    fs.writeFileSync(target, 'tampered')
    await assert.rejects(call('pack.attestations', args), { code: 'ENOTCACHED' })
    assert.equal(fs.readFileSync(target, 'utf8'), 'tampered')
    for (const method of ['pack.attestations', 'pack.attestationRoute']) {
      for (const bad of [null, [], [null, ...args.slice(1)], [subject, 1]]) {
        await assert.rejects(call(method, bad), { code: 'EAPIPROTOCOL' })
      }
    }
  }
  console.log(JSON.stringify({ direct, failed, verified, contrasts, protection }))
}

suite('attestations.jsonl', check).catch(e => { console.error(e); process.exitCode = 1 })
