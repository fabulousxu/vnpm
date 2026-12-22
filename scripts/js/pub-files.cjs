'use strict'

// Separate from real SDK verification in pub-proof.cjs. Observe the
// attachment, the verification boundary, and refusal propagation only.
const fs = require('node:fs')
const { join } = require('node:path')
const { createHash } = require('node:crypto')
const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const npm = process.argv[2]
const tar = fs.readFileSync(join(npm, 'workspaces/libnpmpublish/test/fixtures/npmcli-libnpmpublish-test-1.0.0.tgz'))
const tag = 'publish/lib/publish.js'
const file = './input.json'
let record
let policy
let state

const install = path => {
  const key = require.resolve(path)
  require(key)
  require.cache[key].exports = {
    verify: async bundle => {
      record.push(['verified-input', JSON.stringify(bundle)])
      if (policy === 'reject') {
        throw Object.assign(new Error('fixture verification failed'), { code: 'EFIXTURE' })
      }
      if (policy === 'file') {
        fs.writeFileSync(file, '{"replacement":true}')
      }
      if (policy === 'memory') {
        bundle.mediaType = 'replacement'
      }
      if (policy === 'bytes') {
        state.fill(0)
      }
    },
  }
}
install(join(npm, 'node_modules/sigstore'))
install('../../workspaces/sigstore.cjs')
const publish = require('../../workspaces/libnpmpublish/lib/publish.js')

const bundle = (data, name, version, media) => {
  const sha512 = createHash('sha512').update(data).digest('hex')
  const item = { name: 'pkg:npm/' + name.replace('@', '%40') + '@' + version, digest: { sha512 } }
  const encoded = Buffer.from(JSON.stringify({ subject: [item] })).toString('base64')
  return { mediaType: media, dsseEnvelope: { payload: encoded }, extra: '𐐀⚡' }
}
const submit = (pkg, doc, stage, mode, data = tar) => async (fn, opts, effects) => {
  fs.writeFileSync(file, JSON.stringify(doc, null, 2))
  record = effects
  policy = mode
  state = Buffer.from(data)
  const res = await fn(pkg, state, { ...opts, stage, provenanceFile: file })
  return [res.status, res.bodyUsed, Object.hasOwn(res, 'stageId'), res.stageId, res.transparencyLogUrl]
}
const unpack = outcome => JSON.parse(outcome.requests[0].body)._attachments
const code = outcome => outcome.state.error?.properties[1].find(x => x[0] === 'code')?.[3][1]
const answer = [201, { stageId: 'stage-1' }]

const tests = async (compare, protect, origin, contrast) => {
  for (const stage of [false, true]) {
    for (const name of ['p', '@s/p']) {
      for (const version of ['1.0.0', '1.0.1-pre.2', 'v2.0.0', '1.0.0+build']) {
        const pkg = { name, version, patchedDependencies: { x: 'test' } }
        const clean = version.split('+')[0].replace(/^v/, '')
        const key = name + '-' + clean
        for (const media of ['application/vnd.dev.sigstore.bundle+json;version=0.2', 'test/β', undefined]) {
          const doc = bundle(tar, name, version, media)
          const expected = JSON.stringify(doc)
          for (const mode of ['plain', 'file', 'bytes']) {
            const result = await compare(tag, submit(pkg, doc, stage, mode), [answer])
            assert(!result.state.error)
            assert.deepEqual(result.effects, [['verified-input', expected]])
            const parts = unpack(result)
            assert.deepEqual(Object.keys(parts), [key + '.tgz', key + '.sigstore'])
            assert.equal(parts[key + '.tgz'].data, tar.toString('base64'))
            assert.equal(parts[key + '.sigstore'].data, expected)
            assert.equal(parts[key + '.sigstore'].length, expected.length)
            assert.equal(parts[key + '.sigstore'].content_type, media)
          }
          const bad = await compare(tag, submit(pkg, doc, stage, 'reject'))
          assert.equal(code(bad), 'EFIXTURE')
          assert.deepEqual(bad.effects, [['verified-input', expected]])
        }
        const document = bundle(tar, name, version, 'original')
        const invoke = submit(pkg, document, stage, 'memory')
        const { original, native } = await contrast(tag, invoke, [answer], [answer])
        const part = key + '.sigstore'
        assert.equal(unpack(original)[part].content_type, 'replacement')
        assert.equal(unpack(native)[part].content_type, 'original')
        assert.equal(unpack(native)[part].data, JSON.stringify(document))
        assert.deepEqual(original.effects, native.effects)
        const malformed = Buffer.from('not a package')
        const wrong = bundle(malformed, name, version, 'fixture')
        const refused = await protect(tag, submit(pkg, wrong, stage, 'plain', malformed))
        assert.equal(code(refused), 'TAR_BAD_ARCHIVE')
        assert.deepStrictEqual(refused.effects, [])
      }
    }
  }
}
runCases('pub-files.jsonl', { [tag]: publish }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
