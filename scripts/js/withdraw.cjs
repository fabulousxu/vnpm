'use strict'

const assert = require('node:assert/strict')
const { join } = require('node:path')
const { runCases } = require('./api-live.cjs')
const npa = require(join(process.argv[2], 'node_modules/npm-package-arg'))
const { call } = require('../../workspaces/bridge.cjs')
const unpublish = require('../../workspaces/libnpmpublish/lib/unpublish.js')
const tag = 'publish/lib/unpublish.js'
const yes = [200, { ok: true }]
const no = [404, { error: 'missing' }]
const a = '1.0.0'
const b = '1.1.0'
const c = '2.0.0'
const name = 'demo'
const scoped = '@s/demo'
const ready = result => {
  assert.deepStrictEqual(result.state, { kind: 'promise', events: [], result: ['boolean', true] })
  assert.equal(result.pending, 0)
}
const refused = (result, code) => {
  assert(result.state.error, JSON.stringify(result))
  if (code) {
    const entry = result.state.error.properties[1].find(row => row[0] === 'code')
    assert.equal(entry[3][1], code)
  }
}
const input = (spec, options) => (lib, opts, log) =>
  lib(spec, Object.freeze({ ...opts, ...(typeof options === 'function' ? options(log) : options) }))
const make = (base, pkg, versions, latest) => {
  const short = pkg.split('/').pop()
  const all = Object.fromEntries(versions.map(version => [version, {
    name: pkg, version, dist: { tarball: base + pkg + '/-/' + short + '-' + version + '.tgz' },
  }]))
  return {
    _id: pkg, name: pkg, _rev: '1-first', _revisions: { start: 1, ids: ['first'] },
    versions: all, label: '测试', _attachments: { tar: {} },
    'dist-tags': { latest, stable: a, candidate: b, gone: latest, other: '3' },
    time: { created: '2026', [b]: 'now' }, extra: [false, null, 1.25],
  }
}
const tests = async (compare, protect, origin, contrast) => {
  const base = origin + '/mock/'
  const first = make(base, name, [a, b, c], b)
  const next = { ...make(base, name, [a, c], c), _rev: '2-last' }
  const full = [[200, first], yes, [200, next], yes]
  const version = name + '@' + b
  for (const pkg of [name, scoped, '@team/other-name', 'demo.1', 'legacy_NAME']) {
    for (const opts of [{}, { force: true }, { headers: { 'x-test': 'ok' }, authType: 'web',
      npmCommand: 'unpublish', npmSession: 'test', userAgent: 'client' },
    { forceAuth: { token: 'test' } }, { otp: '246810' }]) {
      const doc = make(base, pkg, [a], a)
      for (const spec of [pkg, pkg + '@', pkg + '@*', pkg + '@' + a, npa(pkg), npa(pkg + '@' + a),
        { name: pkg, rawSpec: a }, { raw: pkg + '@' + a }]) {
        const result = await compare(tag, input(spec, opts), [[200, doc], yes])
        ready(result)
        const path = '/mock/' + pkg.replace('/', '%2f')
        assert.deepStrictEqual(result.requests.map(r => [r.method, r.path]),
          [['GET', path + '?write=true'], ['DELETE', path + '/-rev/1-first']])
      }
      for (const latest of [a, b, c]) {
        const before = make(base, pkg, [a, b, c, '1.0.0-pre.1'], latest)
        const after = make(base, pkg, [a, c, '1.0.0-pre.1'], c)
        after._rev = 'two'
        const result = await compare(tag, input(pkg + '@' + b, opts),
          [[200, before], yes, [200, after], [204, '']])
        ready(result)
        const path = '/mock/' + pkg.replace('/', '%2f')
        assert.deepStrictEqual(result.requests.map(r => [r.method, r.path]), [
          ['GET', path + '?write=true'], ['PUT', path + '/-rev/1-first'], ['GET', path + '?write=true'],
          ['DELETE', '/mock/' + pkg + '/-/' + pkg.split('/').pop() + '-' + b + '.tgz/-rev/two'],
        ])
        const saved = JSON.parse(result.requests[1].body)
        assert.deepStrictEqual(Object.keys(saved.versions), [a, c, '1.0.0-pre.1'])
        assert.deepStrictEqual(saved['dist-tags'], latest === b
          ? { stable: a, other: '3', latest: c } : { latest, stable: a, gone: latest, other: '3' })
        assert(!('_revisions' in saved || '_attachments' in saved))
      }
      ready(await compare(tag, input(pkg + '@9.9.9', opts), [[200, doc]]))
      const compact = { name: pkg, version: a, _rev: '1-a', 'dist-tags': { latest: a } }
      ready(await compare(tag, input(pkg + '@' + a, opts), [[200, compact], yes]))
    }
  }
  for (const root of ['/nested/', '/path/to/registry/']) {
    const registry = origin + root
    const pkg = make(registry, scoped, [a, b], b)
    const after = { ...make(registry, scoped, [a], a), _rev: '2-abc' }
    for (const opts of [{ registry }, { '@s:registry': registry },
      { registry, ['//' + new URL(origin).host + root + ':_authToken']: 'scoped-fixture' }]) {
      const steps = [[200, pkg], yes, [200, after], yes]
      const spec = npa(scoped + '@' + b)
      if (opts['@s:registry']) {
        const { original, native } = await contrast(tag, input(spec, opts), steps, steps)
        ready(original)
        ready(native)
        const tail = scoped + '/-/demo-' + b + '.tgz/-rev/2-abc'
        const oldPath = root + (root.slice('/mock/'.length) + tail).replace(/^\/+/, '')
        const path = root + tail
        assert.notEqual(path, oldPath)
        assert.equal(original.requests[3].path, oldPath)
        assert.equal(native.requests[3].path, path)
        assert.deepStrictEqual(native.requests[3], { ...original.requests[3], path })
        assert.deepStrictEqual(original.requests.slice(0, 3), native.requests.slice(0, 3))
        assert.deepStrictEqual(native.logs, original.logs.map(row =>
          row.map(v => typeof v === 'string' ? v.replace(oldPath, path) : v)))
        assert(native.requests.every(req => req.path.startsWith(root)))
      }
      const result = await compare(tag, input(spec, { registry, ...opts }), steps)
      ready(result)
      assert(result.requests.every(req => req.path.startsWith(root)))
    }
  }
  for (const code of [401, 403, 404, 409, 429, 500, 503]) {
    for (let i = 0; i < 4; i++) {
      const steps = [...full.slice(0, i), [code, { message: 'blocked' }, { 'npm-notice': 'registry' }]]
      const result = await compare(tag, input(version), steps)
      if (code === 404) {
        ready(result)
      } else {
        refused(result, 'E' + code)
      }
    }
  }
  for (const spec of [name, version, npa(scoped), scoped + '@*']) {
    ready(await compare(tag, input(spec), [no]))
  }
  for (const spec of [null, {}, undefined, 2, '@', 'ftp://bad/package']) {
    refused(await compare(tag, input(spec)))
  }
  for (const v of [a, b, c]) {
    const bad = { ...first }
    if (v === a) {
      delete bad['dist-tags']
    } else if (v === b) {
      bad['dist-tags'] = null
    } else {
      bad.versions = { ...bad.versions, wrong: {} }
    }
    const result = await compare(tag, input(version), [[200, bad]])
    assert.equal(result.state.error.name, 'TypeError')
  }
  for (let i = 0; i < 4; i++) {
    const steps = [...full.slice(0, i), [401, 'one-time pass'], ...full.slice(i)]
    const opts = log => ({ otpPrompt: async () => { log.push('otp'); return '224466' } })
    const result = await compare(tag, input(version, opts), steps)
    ready(result)
    assert.deepEqual(result.effects, ['otp'])
    assert.equal(result.requests[i + 1].headers['npm-otp'], '224466')
  }
  const expectStop = async (spec, opts, legacy, secure, code) => {
    const { original, native } = await contrast(tag, input(spec, opts), legacy, secure)
    assert.deepStrictEqual(native.requests, original.requests.slice(0, secure.length))
    if (code) {
      refused(native, code)
    } else {
      ready(native)
    }
    return original
  }
  for (const props of [{}, { version: b }, { version: a, 'dist-tags': { latest: b } },
    { version: b, 'dist-tags': { latest: a } }, { version: b, 'dist-tags': { latest: b, other: a } },
    { version: b, 'dist-tags': { latest: b }, time: { [a]: 'also present' } },
    { version: b, 'dist-tags': { latest: b }, time: true }]) {
    const read = [200, { name, _rev: '1-a', ...props }]
    const old = await expectStop(version, {}, [read, yes], [read], 'EUNPUBLISH')
    ready(old)
    assert.equal(old.requests[1].method, 'DELETE')
  }
  for (const patch of [{ _rev: 'one/two' }, { _rev: '..' }, { _rev: '' },
    { _rev: null }, { name: 'other' }]) {
    const read = [200, { ...make(base, name, [b], b), ...patch }]
    ready(await expectStop(version, {}, [read, yes], [read], 'EUNPUBLISH'))
  }
  for (const file of ['other/-/other-1.1.0.tgz', 'demo/-/demo-9.0.0.tgz',
    'demo/-/wrong', 'demo%2f..%2f/-/demo-1.1.0.tgz']) {
    const bad = structuredClone(first)
    bad.versions[b].dist.tarball = origin + '/mock/' + file
    const result = await expectStop(version, {}, [[200, bad], ...full.slice(1)], [[200, bad]], 'EUNPUBLISH')
    ready(result)
    assert.equal(result.requests[3].path, '/mock/' + file + '/-rev/2-last')
  }
  for (const doc of [first, { ...next, name: 'other' }, { ...next, _rev: 'bad/rev' },
    { ...next, versions: {} }, { ...next, versions: null }]) {
    const steps = [...full.slice(0, 2), [200, doc]]
    ready(await expectStop(version, {}, [...steps, yes], steps, 'EUNPUBLISH'))
  }
  for (const spec of [name, version]) {
    const legacy = spec === name ? [full[0], yes] : full
    ready(await expectStop(spec, { dryRun: true }, legacy, [full[0]]))
    ready(await expectStop(spec, { offline: true }, [no], [], 'ENOTCACHED'))
  }
  const redirect = [307, '', { location: '/mock/other' }]
  for (const i of [0, 1, 2, 3]) {
    const firstPart = [...full.slice(0, i), redirect]
    const result = await expectStop(version, {}, [...firstPart, no], firstPart, 'EUNSAFEREDIRECT')
    ready(result)
    assert.equal(result.requests[i + 1].path, '/mock/other')
  }
  for (const spec of ['.', '/tmp/path', 'file:./demo.tgz', 'github:demo/demo', 'alias@npm:demo',
    'demo@latest', 'demo@^1', 'demo@>=1.0.0', 'demo@https://host.test/test.tgz',
    { name: 1, rawSpec: '*' }, { name, rawSpec: 1 }]) {
    refused(await protect(tag, input(spec)), 'EUNPUBLISH')
  }
  const bad = { raw: null }
  bad.raw = bad
  assert.equal((await protect(tag, input(bad))).state.error.name, 'RangeError')
  for (const [method, data] of [['start', false], ['start', []], ['plan', []],
    ['plan', [name, base, null, true]], ['plan', [version, base, first, 'no']], ['remove', null],
    ['remove', [name, 'demo/-/demo-1.1.0.tgz', next]],
    ['remove', [version, 'other/-/bad.tgz', next]], ['remove', [version, '/other', next]]]) {
    const result = await protect(tag, () => call('withdraw.' + method, data))
    assert(result.state.error)
  }
}

runCases('withdraw.jsonl', { [tag]: unpublish }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
