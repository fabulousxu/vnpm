'use strict'

const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { createHash } = require('node:crypto')
const { gunzipSync } = require('node:zlib')
const { join } = require('node:path')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const { send } = require('../../workspaces/binary.cjs')
const publish = require('../../workspaces/libnpmpublish/lib/publish.js')

const tag = 'publish/lib/publish.js'
const fixture = JSON.parse(readFileSync('fixture.json'))
const sample = readFileSync(join(process.argv[2], 'workspaces/libnpmpublish/test/fixtures/npmcli-libnpmpublish-test-1.0.0.tgz'))
const archives = [sample, ...fixture.good.map(b => Buffer.from(b, 'base64'))]
const accepted = [201, { ok: true, stageId: 'stage-1' }, { 'content-type': 'application/json', 'x-test': 'fixture' }]
const base = { name: 'p', version: '1.2.3' }
const digest = (data, name, encoding) => createHash(name).update(data).digest(encoding)
const input = (pkg, opts = {}, data = sample) => (fn, options, log) => {
  const before = JSON.stringify(pkg)
  const pending = fn(pkg, data, { ...options, ...opts })
  assert(pending instanceof Promise)
  return pending.then(res => {
    assert.equal(JSON.stringify(pkg), before)
    log.push([res.url, res.status, res.statusText, res.ok, res.headers.raw(), res.bodyUsed,
      Object.hasOwn(res, 'stageId'), res.stageId, res.transparencyLogUrl])
    return res.constructor.name
  })
}
const ready = (result, stage = false, stageId = 'stage-1') => {
  assert.deepEqual(result.state, { kind: 'promise', events: [], result: ['string', 'Response'] })
  assert.equal(result.pending, 0)
  assert.equal(result.effects[0][5], stage)
  assert.equal(result.effects[0][6], stage)
  assert.equal(result.effects[0][7], stage ? stageId : undefined)
  assert.equal(result.effects[0][8], undefined)
}
const refused = (result, code) => {
  assert(result.state.error)
  if (code) {
    assert.equal(result.state.error.properties[1].find(x => x[0] === 'code')[3][1], code)
  }
}
const unpack = req => JSON.parse(req.headers['content-encoding'] === 'gzip' ? gunzipSync(req.body) : req.body)
const check = (r, pkg, opts, data, version, dest) => {
  ready(r, !!opts.stage)
  const req = r.requests[0]
  const name = pkg.name
  const path = name.replace('/', '%2f')
  assert.equal(req.method, opts.stage ? 'POST' : 'PUT')
  assert.equal(req.path, dest + (opts.stage ? '-/stage/package/' : '') + path)
  assert.equal(req.headers['content-type'], 'application/json')
  const doc = unpack(req)
  const published = doc.versions[version]
  assert.equal(published.version, version)
  assert.equal(published._id, name + '@' + version)
  assert.equal(published._nodeVersion, process.versions.node)
  assert.equal(published._npmVersion, opts.npmVersion ?? pkg._npmVersion)
  assert.equal(doc.access, opts.access ?? null)
  assert(!Object.hasOwn(published, 'patchedDependencies'))
  assert.equal(published.dist.shasum, digest(data, 'sha1', 'hex'))
  assert.equal(published.dist.integrity, 'sha512-' + digest(data, 'sha512', 'base64'))
  assert.deepStrictEqual(doc._attachments, {
    [name + '-' + version + '.tgz']: {
      content_type: 'application/octet-stream', data: data.toString('base64'), length: data.length,
    },
  })
}
const tests = async (compare, protect, origin, contrast) => {
  const host = new URL(origin).host
  let i = 0
  for (const stage of [false, true]) {
    for (const name of ['p', '@s/p', 'Old_Pkg', '@s/old-Pkg']) {
      for (const [version, clean] of [['1.2.3', '1.2.3'], ['v1.0.0+build', '1.0.0'], ['= 1.2.3', '1.2.3'],
        ['2.0.0-rc.3', '2.0.0-rc.3'], [' = v1.0.0+exp.sha.5114f85 ', '1.0.0']]) {
        for (const extra of [{}, { access: 'public', npmVersion: '12.2.3', defaultTag: 'next' },
          { access: null, npmVersion: null, algorithms: ['sha1', 'sha512', 'sha512'] },
          { access: name.startsWith('@') ? 'restricted' : 'public', gzip: true },
          { npmVersion: 7, algorithms: ['sha512', 'sha256', 'md5'], headers: { 'x-test': '1' } }]) {
          const opts = { stage, ...extra }
          const pkg = { name, version, description: '中文\n📦', patchedDependencies: { 'q@1': 'patch' } }
          const data = archives[i++ % archives.length]
          const result = await compare(tag, input(pkg, opts, data), [accepted])
          check(result, pkg, opts, data, clean, '/mock/')
          assert.equal(result.requests[0].headers.authorization, 'Bearer fixture')
        }
      }
    }
    for (const more of [{ private: false }, { private: 0 }, { description: null }, { tag: '__proto__' },
      { tag: false }, { tag: 'next' }, { tag: [1] }, { tag: '5' }, { _id: 'old', _npmVersion: 'old' },
      { _nodeVersion: 'old', _resolved: 'file:x' }, { dist: [] }, { dist: [1, '2'] }, { dist: 'str' },
      { dist: { other: true, tarball: 'bad', integrity: 'bad', shasum: 'old' } },
      { dist: { signatures: [{}] } }, { scripts: { prepublish: 'never-run' } }, { patchedDependencies: null }]) {
      const pkg = { ...base, ...more }
      check(await compare(tag, input(pkg, { stage }), [accepted]), pkg, { stage }, sample, base.version, '/mock/')
    }
    for (const [root, dest] of [['/nested/', '/nested/'], ['/a/b', '/a/b/'], ['', '/']]) {
      const scope = { '@s:registry': origin + root, ['//' + host + dest + ':_authToken']: 'scoped' }
      for (const [name, options] of [['@s/q', scope], ['p', { ...scope, scope: 's' }], ['p', { registry: origin + root }]]) {
        const opts = { stage, ...options }
        const pkg = { name, version: base.version }
        const result = await compare(tag, input(pkg, opts), [accepted])
        check(result, pkg, opts, sample, base.version, dest)
      }
    }
    for (const patch of [{ private: true }, { private: {} }, { private: 'false' }, { private: true, packageExtensions: null },
      { packageExtensions: null }, { packageExtensions: false }, { packageExtensions: {} }, { packageExtensions: [] },
      ...['bad name', '_invalid', '.x', '@noscope', 'node_modules', 'favicon.ico', '@s/..', 'a/b', false, '', 0, 3,
        null, undefined].map(name => ({ name })),
      ...['bad', '', '01.2.3', null, 42, false, undefined, 'not a version', '>=1', '1.2', 'next', '01.2.03-rc.1',
        {}].map(version => ({ version }))]) {
      const invoke = input({ ...base, ...patch }, { stage }, Buffer.alloc(0))
      if (stage && Object.hasOwn(patch, 'name') && !patch.name) {
        refused(await protect(tag, invoke))
        for (const attempt of [invoke, input({ ...base, ...patch }, { stage })]) {
          const { original, native } = await contrast(tag, attempt, [accepted])
          ready(original, stage)
          assert.equal(original.requests[0].path, '/mock/-/stage/package/undefined')
          assert.equal(unpack(original.requests[0]).name, '')
          refused(native)
        }
      } else {
        refused(await compare(tag, invoke))
      }
    }
    for (const algorithms of [[], ['sha1'], ['SHA512'], 'sha256', ['bad'], ['sha1', 'bad'], 3, null, {}, false]) {
      refused(await compare(tag, input(base, { stage, algorithms })))
    }
    refused(await compare(tag, input(base, { stage, access: 'restricted' })), 'EUNSCOPED')
    for (const code of [400, 401, 403, 404, 409, 429, 500, 503]) {
      refused(await compare(tag, input(base, { stage }), [[code, { error: 'synthetic' }]]), 'E' + code)
    }
    for (const name of ['p', '@s/q']) {
      for (const version of ['v1.2.3', '1.2.3+test', '1.2.3-rc.0', '= 1.2.3']) {
        const result = await compare(tag, input({ name, version }, { stage }), [[409, { error: 'conflict' }]])
        refused(result, 'E409')
      }
    }
    const otp = [401, { error: 'otp required' }, { 'www-authenticate': 'OTP' }]
    const again = await compare(tag, (fn, opts, log) =>
      input(base, { stage, otpPrompt: async () => { log.push('otp'); return '123456' } })(fn, opts, log),
    [otp, accepted])
    assert.equal(again.requests[1].headers['npm-otp'], '123456')
    assert.deepEqual(again.requests[1].body, again.requests[0].body)
    assert.equal(again.effects[0], 'otp')
    assert.equal(again.state.error, undefined)
    for (const [code, body] of fixture.refused) {
      const { original, native } = await contrast(tag, input(base, { stage }, Buffer.from(body, 'base64')), [accepted])
      ready(original, stage)
      refused(native, code)
    }
    for (const [flag, code] of [['dryRun', 'EDRYRUN'], ['offline', 'ENOTCACHED']]) {
      const { original, native } = await contrast(tag, input(base, { stage, [flag]: true }), [accepted])
      ready(original, stage)
      refused(native, code)
    }
    for (const status of [301, 302, 303, 307, 308]) {
      refused(await protect(tag, input(base, { stage }), [[status, {}, { location: origin + '/mock/new' }]]))
    }
    for (const value of [null, 'not-bytes', {}, new Uint8Array(sample)]) {
      refused(await protect(tag, input(base, { stage }, value)), 'EINVALIDTARBALL')
    }
    const forged = { ...base, private: true, toJSON: () => base }
    refused(await protect(tag, input(forged, { stage })), 'EPRIVATE')
    refused(await protect(tag, input({ ...base, toJSON: () => base }, { stage })), 'EINVALIDPACKAGEMANIFEST')
    for (const key of ['private', 'packageExtensions']) {
      const pkg = Object.assign(Object.create({ [key]: true }), base)
      refused(await protect(tag, input(pkg, { stage })), key === 'private' ? 'EPRIVATE' : 'EPACKAGEEXTENSIONS')
    }
  }
  for (const value of [null, 'bad json', '{}', { stageId: 3 }, { stageId: null }]) {
    const result = await compare(tag, input(base, { stage: true }), [[201, value]])
    if (value === null || value === 'bad json') {
      refused(result)
    } else {
      assert.equal(result.effects[0][7], value.stageId)
    }
  }
  for (const arg of [null, [], {}, [base, '24', null, null, 'latest', ['sha512'], false, 'no', {}]]) {
    refused(await protect(tag, () => call('publish.plan', arg)), 'EAPIPROTOCOL')
    refused(await protect(tag, () => send('publish.prepare', arg, sample)), 'EAPIPROTOCOL')
  }
}

runCases('submission.jsonl', { [tag]: publish }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
