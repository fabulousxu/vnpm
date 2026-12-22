'use strict'

const { readFileSync } = require('node:fs')
const { join } = require('node:path')
const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const npm = process.argv[2]
const fields = JSON.parse(readFileSync('fixture.json'))
const tag = 'publish/lib/publish.js'
const helper = 'publish/lib/provenance.js'
const modules = native => native ? '../../workspaces/libnpmpublish/lib/' : join(npm, 'workspaces/libnpmpublish/lib/')
const ci = require.resolve(join(npm, 'node_modules/ci-info'))
const load = (native, name) => {
  delete require.cache[ci]
  for (const module of ['publish', 'provenance']) {
    delete require.cache[require.resolve(modules(native) + module + '.js')]
  }
  return require(modules(native) + name + '.js')
}
let observed
let behavior
const receipts = [{ logIndex: 2513258 }]
const install = (path, native) => {
  const id = require.resolve(path)
  require(id)
  require.cache[id].exports = {
    attest: async (payload, type, opts) => {
      assert(Buffer.isBuffer(payload))
      assert.equal(type, 'application/vnd.in-toto+json')
      const settings = ['fulcioURL', 'rekorURL', 'tsaServerURL', 'tlogUpload', 'legacyCompatibility',
        'timeout', 'retry', 'identityProvider', 'identityToken']
      if (native) {
        assert(Object.keys(opts).every(k => settings.includes(k)))
      }
      observed.push({ data: payload.toString(), type, opts: settings.map(k => opts[k]) })
      if (behavior === 'failed') {
        throw Object.assign(new Error('signing failed'), { code: 'EATTEST' })
      }
      const text = payload.toString() + (behavior === 'payload' ? ' ' : '')
      return { mediaType: 'application/vnd.dev.sigstore.bundle+json;version=0.3',
        dsseEnvelope: { payload: Buffer.from(text).toString('base64'),
          payloadType: behavior === 'type' ? 'changed' : type },
        verificationMaterial: { tlogEntries: behavior === 'empty' ? [] : receipts } }
    },
  }
}
install(join(npm, 'node_modules/sigstore'), false)
install('../../workspaces/sigstore.cjs', true)
const publish = load(true, 'publish')
const provenance = load(true, 'provenance')
const data = readFileSync(join(npm, 'workspaces/libnpmpublish/test/fixtures/npmcli-libnpmpublish-test-1.0.0.tgz'))
const pkg = { name: '@s/p', version: '1.0.0' }
const gha = { GITHUB_ACTIONS: '1', GITHUB_REPOSITORY: 'org/r', GITHUB_REF: 'refs/tags/v1',
  GITHUB_SERVER_URL: 'https://github.com', ACTIONS_ID_TOKEN_REQUEST_URL: 'https://identity.test/path' }
const gitlab = { GITLAB_CI: 'true', CI_COMMIT_SHA: 'abc', CI_RUNNER_ID: '7', SIGSTORE_ID_TOKEN: 'never-embedded' }
const previous = process.env
const run = (env, action, mode) => async (fn, options, effects) => {
  process.env = Object.assign(Object.create(null), { HOME: previous.HOME, PATH: previous.PATH }, env)
  observed = effects
  behavior = mode
  try {
    return await action(fn, options)
  } finally {
    process.env = previous
  }
}

const submit = (env, extra, mode = 'ok', bytes = data) => run(env, async (fn, opts) => {
  const fresh = load(fn === publish, 'publish')
  const res = await fresh(pkg, bytes, { ...opts, provenance: true, ...extra })
  return { status: res.status, stageId: res.stageId, used: res.bodyUsed, log: res.transparencyLogUrl }
}, mode)
const code = r => r.state.error?.properties[1].find(k => k[0] === 'code')?.[3][1]
const accepted = [201, { stageId: 'stage-1' }]
const yes = [200, { public: true }]
const hidden = [200, { public: false }]
const checkBody = (r, stage, mode) => {
  assert.equal(r.state.error, undefined)
  assert.equal(r.effects.length, 1)
  const write = r.requests.at(-1)
  assert.equal(write.path, '/mock/' + (stage ? '-/stage/package/' : '') + '@s%2fp')
  const body = JSON.parse(write.body)
  const parts = body._attachments
  assert.equal(write.method, stage ? 'POST' : 'PUT')
  assert.equal(parts['@s/p-1.0.0.tgz'].data, data.toString('base64'))
  const proof = parts['@s/p-1.0.0.sigstore']
  const bundle = JSON.parse(proof.data)
  assert.equal(proof.length, proof.data.length)
  assert.equal(Buffer.from(bundle.dsseEnvelope.payload, 'base64').toString(), r.effects[0].data)
  assert.equal(r.effects[0].data.includes('never-embedded'), false)
  assert.equal(r.logs.filter(row => row[0] === 'notice').length, mode === 'empty' ? 1 : 2)
}

const tests = async (compare, protect, origin, contrast) => {
  for (const { env, subject } of fields) {
    const result = await compare(helper, run(env, fn => {
      const { generateProvenance } = load(fn === provenance, 'provenance')
      return generateProvenance([subject], {})
    }))
    if (result.effects.length) {
      assert.deepEqual(JSON.parse(result.effects[0].data).subject, [subject])
      assert(!result.effects[0].data.includes('never-embedded'))
      assert(!result.state.error)
    } else {
      assert.equal(code(result), 'ERR_INVALID_ARG_TYPE')
    }
  }
  for (const stage of [false, true]) {
    for (const env of [gha, gitlab, { ...gha, ...gitlab }]) {
      for (const access of [null, 'public', 'restricted']) {
        const prefix = access === 'public' ? [] : [yes]
        const options = { stage, access, otp: '123456', command: 'custom',
          headers: { 'x-fixture': 'case' }, fulcioURL: 'https://issuer.test', rekorURL: 'https://rekor.test',
          tsaServerURL: 'https://time.test', timeout: 20000, identityToken: 'never-embedded', tlogUpload: true }
        for (const mode of ['ok', 'empty', 'failed']) {
          const result = await compare(tag, submit(env, options, mode),
            mode === 'failed' ? prefix : [...prefix, accepted])
          if (access !== 'public') {
            assert.equal(result.requests[0].path, '/mock/-/package/@s%2fp/visibility')
            assert.equal(result.requests[0].method, 'GET')
          }
          if (mode === 'failed') {
            assert.equal(code(result), 'EATTEST')
          } else {
            checkBody(result, stage, mode)
          }
        }
      }
      for (const [reply, reason] of [[hidden, 'EUSAGE'], [[200, {}], 'EUSAGE'], [[404, {}], 'EUSAGE'],
        [[401, {}], 'E401'], [[500, {}], 'E500'], [[403, {}], 'E403']]) {
        const result = await compare(tag, submit(env, { stage }, 'ok', Buffer.alloc(0)), [reply])
        assert.equal(code(result), reason)
        assert.equal(result.effects.length, 0)
      }
      for (const value of ['false', 'true', 1, {}]) {
        const response = [200, { public: value }]
        const { original, native } = await contrast(tag, submit(env, { stage }), [response, accepted], [response])
        checkBody(original, stage, 'ok')
        assert.equal(code(native), 'EUSAGE')
        assert.deepEqual(native.effects, [])
      }
      for (const mode of ['payload', 'type']) {
        const { original, native } = await contrast(tag, submit(env, { stage, access: 'public' }, mode), [accepted])
        assert(!original.state.error)
        assert.equal(code(native), 'EPROVENANCE')
        assert.deepStrictEqual(native.effects, original.effects)
      }
    }
    for (const env of [{}, { CI: 'false' }, { GITHUB_ACTIONS: 'true' }, { GITLAB_CI: 'true' },
      { CI_NAME: 'codeship' }, { JENKINS_URL: 'test', BUILD_ID: '1' }, { CIRCLECI: '1' }]) {
      const result = await compare(tag, submit(env, { stage }, 'ok', Buffer.alloc(0)))
      assert.equal(code(result), 'EUSAGE')
      assert.deepStrictEqual(result.effects, [])
    }
    for (const key of ['rekorURL', 'fulcioURL', 'tsaServerURL']) {
      for (const bad of ['http://example.test/', 'https://user@example.test/', 'file:///x', 'https://example.test/#x']) {
        const result = await protect(tag, submit(gha, { [key]: bad, stage, access: 'public' }))
        assert.equal(code(result), 'EPROVENANCE')
        assert.deepEqual(result.effects, [])
      }
    }
    const reject = await protect(tag, submit(gha, { stage, access: 'public' }, 'ok', Buffer.alloc(0)))
    assert.equal(code(reject), 'TAR_BAD_ARCHIVE')
    assert.deepEqual(reject.effects, [])
  }
  for (const k of ['ciFields', 'permission', 'statement', 'receipt']) {
    for (const input of [false, 'bad', [], {}]) {
      assert.equal(code(await protect(tag, () => call('publish.' + k, input))), 'EAPIPROTOCOL')
    }
  }
}
runCases('pub-ci.jsonl', { [tag]: publish, [helper]: provenance }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
