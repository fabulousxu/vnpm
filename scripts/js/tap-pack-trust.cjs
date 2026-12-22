'use strict'

const t = require('tap')
const nock = require('nock')
const { generateKeyPairSync, sign, createHash } = require('node:crypto')
const { join } = require('node:path')
const { readFileSync, mkdirSync, writeFileSync, mkdtempSync } = require('node:fs')
const { homedir } = require('node:os')
const inject = require('./fixtures/vnpm-inject.cjs')
const { call } = require('../vnpm-adapter/workspaces/bridge.cjs')
const trust = require('../vnpm-adapter/workspaces/pack-trust.cjs')
const { inspect } = require('../vnpm-adapter/workspaces/pack-registry.cjs')
const site = 'https://registry.test'
const registry = site + '/r/'
const keyName = '//registry.test/r/:_keys'
const options = { registry, retry: { retries: 0 } }
const tarball = registry + 'file.tgz'
const version = '1.0.0'
const inspectOne = (name, dist, opts) => inspect({ name, rawSpec: version }, {
  name, time: { [version]: '2023-02-09T20:11:40.000Z' },
  'dist-tags': { latest: version }, versions: { [version]: { name, version, dist } },
}, { ...options, ...opts }, registry)
nock.disableNetConnect()

t.test('verify the exact package claim with a public key, scoped to the registry', async t => {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' })
  const integrity = 'sha512-' + createHash('sha512').update('pack').digest('base64')
  const keyid = 'one'
  const sig = sign('sha256', Buffer.from('p@1.0.0:' + integrity), privateKey).toString('base64')
  const signatures = [{ keyid, sig }]
  const key = { keyid, pemkey: publicKey }
  const expires = '2025-01-01T00:00:00Z'
  const pemkey = publicKey.export({ type: 'spki', format: 'pem' })
  t.same(trust.publicKey({ keyid, pemkey, expires }), { ...trust.publicKey(key), expires })
  t.throws(() => trust.publicKey({ pemkey: 'broken' }), { code: 'EINVALIDSIGNATUREKEY' })
  const opts = { verifySignatures: true, [keyName]: [key, { keyid, pemkey: 'broken' }] }
  const plain = await inspectOne('p', { tarball, integrity }, { verifySignatures: true })
  t.equal(plain.pkg._signatures, undefined)
  const result = await inspectOne('p', { tarball, integrity, signatures }, opts)
  t.equal(result.pkg._signatures, signatures)
  t.same(trust.keys(site + '/', opts), [])
  await t.rejects(inspectOne('p', { tarball, integrity, signatures: {} }, opts),
    { code: 'EINVALIDSIGNATURE' })
  const bad = inject('pack-trust.cjs', { 'bridge.cjs': { call: async () => false } })
  await t.rejects(bad.verify(registry, result.pkg, null, result.input, opts), { code: 'EVERIFIER' })
})

t.test('inspect signed provenance using a fresh local TUF repository', async t => {
  const read = path => JSON.parse(readFileSync(path))
  const fixture = read(JSON.parse(process.env.VNPM_API_TAP).attest)
  const name = 'sigstore'
  const bundle = read(join(__dirname, '../../../test/fixtures/sigstore/valid-sigstore-attestations.json'))
  const path = '/r/-/npm/v1/attestations/' + name + '@' + version
  const attestations = { url: 'https://elsewhere.test' + path + '?ignore#fragment' }
  const dist = { ...fixture.dist[name], tarball, attestations }
  const keys = fixture.keys.filter(k => k.keyUsage === 'npm:signatures').map(k => ({
    keyid: k.keyId,
    pemkey: '-----BEGIN PUBLIC KEY-----\n' + k.publicKey.rawBytes + '\n-----END PUBLIC KEY-----',
    expires: k.publicKey.validFor.end,
  }))
  const tufCache = mkdtempSync(join(homedir(), 'vnpm-tuf-'))
  const root = join(tufCache, 'tuf-repo-cdn.sigstore.dev')
  mkdirSync(join(root, 'targets'), { recursive: true })
  for (const [file, text] of Object.entries(fixture.repository)) {
    writeFileSync(join(root, file), text)
  }
  const before = await inspectOne(name, dist, {})
  t.equal(before.pkg._attestations, attestations)
  t.equal(before.pkg._attestationBundles, undefined)
  const opts = { [keyName]: keys, tufCache, verifyAttestations: true }
  const server = nock(site).get(path).reply(200, bundle)
  t.teardown(() => server.done())
  const result = await inspectOne(name, dist, opts)
  t.equal(result.pkg._attestations, attestations)
  t.same(result.pkg._attestationBundles, bundle.attestations)
  const denied = inject('pack-trust.cjs', { 'bridge.cjs': { call: async () => [false] } })
  await t.rejects(trust.attest(registry, before.pkg, version, before.input, options),
    { code: 'EAPIPROTOCOL' })
  const args = [registry, result.pkg, version, result.input, options]
  await t.rejects(denied.attest(...args), { code: 'EUNSAFEURL' })

  // Exercise malformed replies at the adapter boundary separately from
  // the signed, end-to-end verification above.
  const failure = (body, error) => inject('pack-trust.cjs', {
    'registry.cjs': { sendPrepared: async () => null },
    'packument.cjs': { metadata: async () => body },
    'bridge.cjs': { call: async (method, fields) => {
      if (method !== 'pack.attestations') {
        return call(method, fields)
      }
      t.equal(fields[3], join(homedir(), '.npm', '_tuf'))
      if (error) {
        throw error
      }
      return false
    } },
  }).attest(...args)
  await t.rejects(failure(null), { code: 'EVERIFIER' })
  const bad = Object.assign(new Error('invalid bundle'), { code: 'EATTESTATIONVERIFY', keyid: null })
  await t.rejects(failure({ attestations: [null, {}] }, bad), { code: bad.code })
  t.equal(bad.keyid, undefined)
  const broken = Object.assign(new Error('broken'), { code: bad.code, keyid: 'other' })
  await t.rejects(failure({}, broken), { code: bad.code, keyid: 'other' })
})
