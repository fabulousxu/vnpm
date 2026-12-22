'use strict'

// The signature verifier, bundle conversion, TUF client, target verification
// and trust root are real. Only TUF downloads are served from local bytes.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { createHash } = require('node:crypto')
const { join, resolve } = require('node:path')
const { gunzipSync: gunzip } = require('node:zlib')
const { runCases } = require('./api-live.cjs')
const { send } = require('../../workspaces/binary.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const publish = require('../../workspaces/libnpmpublish/lib/publish.js')
const verify = require('../../workspaces/libnpmpublish/lib/provenance.js').verifyProvenance
const npm = process.argv[2]
const source = join(npm, 'workspaces/libnpmpublish')
const reference = require(join(source, 'lib/provenance.js')).verifyProvenance
const files = join(source, 'test/fixtures')
const tar = fs.readFileSync(join(files, 'npmcli-libnpmpublish-test-1.0.0.tgz'))
const { records, repository } = JSON.parse(fs.readFileSync('fixture.json'))
const tag = 'publish/lib/publish.js'
const pkg = { name: '@npmcli/libnpmpublish-test', version: '1.0.0' }
const subject = { name: 'pkg:npm/%40npmcli/libnpmpublish-test@1.0.0',
  digest: { sha512: createHash('sha512').update(tar).digest('hex') } }
const code = result => result.state.error?.properties[1].find(f => f[0] === 'code')?.[3][1]
const file = name => join(files, name + '.json')
const local = './provided.json'
let sequence = 0
let requests
const init = () => {
  requests = []
  process.env.XDG_DATA_HOME = resolve('trust-' + sequence++)
  const cache = join(process.env.XDG_DATA_HOME, 'sigstore-js/tuf-repo-cdn.sigstore.dev')
  fs.mkdirSync(cache, { recursive: true })
  fs.writeFileSync(join(cache, 'root.json'), repository['root.json'])
}

globalThis.fetch = async (url, options) => {
  const endpoint = new URL(url)
  assert.equal(endpoint.origin, 'https://tuf-repo-cdn.sigstore.dev')
  assert.equal(options.method || 'GET', 'GET')
  assert(!options.body)
  assert.deepEqual(Object.keys(options.headers), ['User-Agent'])
  const name = endpoint.pathname.slice(1)
  requests.push([name, options.headers])
  if (name === '2.root.json') {
    return new Response('{}', { status: 404 })
  }
  assert(Object.hasOwn(repository, name))
  return new Response(repository[name])
}

const verifyFile = (expected, path) => async (fn, opts, effects) => {
  init()
  const check = fn === publish ? verify : reference
  assert.equal(check.name, 'verifyProvenance')
  assert.equal(check.length, 2)
  try {
    return await check(expected, path)
  } finally {
    effects.push(requests)
  }
}
const submit = (path, stage, extra = {}, bytes = tar) => async (fn, opts, effects) => {
  init()
  try {
    const r = await fn(pkg, bytes, { ...opts, provenanceFile: path, stage, ...extra })
    return [r.status, r.bodyUsed, r.stageId, r.transparencyLogUrl]
  } finally {
    effects.push(requests)
  }
}
const assertTuf = result => {
  assert.deepEqual(result.effects[0].map(([name]) => name), [
    '2.root.json', 'timestamp.json', 'snapshot.json', 'targets.json', 'targets/trusted_root.json',
  ])
}

const tests = async (compare, protect, origin) => {
  for (const name of ['keyless-sigstore', 'valid-sigstore', 'valid-tuf-js']) {
    const doc = JSON.parse(fs.readFileSync(join(npm, 'test/fixtures/sigstore', name + '-attestations.json')))
    const { bundle } = doc.attestations.find(a => a.predicateType.startsWith('https://slsa.dev/'))
    const envelope = bundle.dsseEnvelope
    const payload = Buffer.from(envelope.payload, 'base64')
    const [expected] = JSON.parse(payload).subject
    fs.writeFileSync(local, JSON.stringify(bundle))
    const ok = await compare(tag, verifyFile(expected, local))
    assert(!ok.state.error, JSON.stringify(ok.state.error))
    assertTuf(ok)
    envelope.payload = Buffer.concat([payload, Buffer.from(' ')]).toString('base64')
    fs.writeFileSync(local, JSON.stringify(bundle))
    const bad = await compare(tag, verifyFile(expected, local))
    assert.equal(code(bad), 'TLOG_BODY_ERROR')
    assertTuf(bad)
  }
  for (const entry of records) {
    assert.deepEqual(entry.subject, subject)
    fs.writeFileSync(local, JSON.stringify(entry.bundle))
    const result = await compare(tag, verifyFile(subject, local))
    assert(result.state.error)
    if (result.effects[0].length) {
      assertTuf(result)
    }
  }
  for (const stage of [false, true]) {
    for (const name of ['bad-bundle', 'bad-dsse-payload-bundle', 'no-provenance-envelope-bundle',
      'no-provenance-subject-bundle', 'multi-subject-provenance-bundle',
      'digest-mismatch-provenance-bundle', 'valid-bundle', 'invalid-signature-bundle', 'absent']) {
      const result = await compare(tag, submit(file(name), stage))
      assert(result.state.error)
      if (name === 'valid-bundle' || name === 'invalid-signature-bundle') {
        assert.equal(code(result), 'TIMESTAMP_ERROR')
        assertTuf(result)
      } else {
        assert.deepEqual(result.effects, [[]])
      }
    }
    const conflict = await compare(tag, submit(local, stage, { provenance: true }))
    assert.equal(code(conflict), 'EUSAGE')
    const off = await protect(tag, submit(file('valid-bundle'), stage, { offline: true }))
    assert.equal(code(off), 'ENOTCACHED')
    assert.deepEqual(off.effects, [[]])
    const empty = await compare(tag, submit(file('valid-bundle'), stage, {}, Buffer.alloc(0)))
    assert.equal(empty.state.error.message, 'Provenance subject digest does not match the package')
    assert.deepEqual(empty.effects, [[]])
  }
  const fields = [pkg, '24', null, null, 'latest', ['sha512'], false, false, { registry: origin + '/mock/' }]
  const job = [fields, false, true, false]
  const id = await protect(tag, async () => {
    const { metadata } = await send('publish.subject', job, tar)
    return metadata.subject
  })
  assert.equal(id.state.error, undefined)
  const b = JSON.parse(fs.readFileSync(file('valid-bundle')))
  for (const data of [Buffer.concat([tar, tar]), gunzip(tar)]) {
    const refused = await protect(tag, () => send('publish.attach', [fields, b], data))
    assert.equal(refused.state.error.message, 'Provenance subject digest does not match the package')
  }
  for (const raw of [null, [], {}, [fields, false, false, false], [fields, true, 1, false]]) {
    assert.equal(code(await protect(tag, () => send('publish.subject', raw, tar))), 'EAPIPROTOCOL')
  }
  for (const raw of [null, [null, b], [{ name: 'x' }, b]]) {
    assert.equal(code(await protect(tag, () => call('publish.inspect', raw))), 'EAPIPROTOCOL')
  }
  assert.equal(code(await protect(tag, () => send('publish.attach', {}, tar))), 'EAPIPROTOCOL')
  fs.symlinkSync(file('valid-bundle'), 'link')
  const blocked = await protect(tag, submit('link', true))
  assert.equal(code(blocked), 'ELOOP')
  assert.deepEqual(blocked.effects, [[]])
  fs.writeFileSync('huge', '')
  fs.truncateSync('huge', 64 * 1024 * 1024 + 1)
  for (const [path, why] of [['.', 'EUNSAFEFILE'], ['huge', 'EAPISIZE']]) {
    const refused = await protect(tag, submit(path, false))
    assert.equal(code(refused), why)
    assert.deepEqual(refused.effects, [[]])
  }
}

runCases('pub-proof.jsonl', { [tag]: publish }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
