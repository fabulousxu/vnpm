'use strict'

const assert = require('node:assert/strict')
const { join } = require('node:path')
const { writeFileSync, mkdirSync } = require('node:fs')
const { suite, brief } = require('./archive-http.cjs')
const { root, cache, reset, capture, normalize } = require('./archive-files.cjs')
const { run: solve, reader, settings } = require('../../workspaces/exec-transport.cjs')
const prepare = require('../../workspaces/exec-cache.cjs')
const Arborist = require(join(process.argv[2], 'workspaces/arborist'))

const version = '1.0.0'
const pkg = (name, extra = {}) => ({ name, version, bin: { tool: 'a.js' }, ...extra })
const projection = tree => Array.from(tree.inventory.values(), n =>
  [n.location, n.name, n.path, n.realpath, n.pkgid, n.isTop, n.package])
const fields = ([location, name, path, realpath, pkgid, isTop, p]) =>
  [location, name, path, realpath, pkgid, isTop, p.name, p.version, p.bin, p._id, p.resolved, p._resolved, p._from]

const check = async (origin, second, run) => {
  const base = origin + '/r/'
  const doc = (name, extra = {}, at = base, headers = {}) => [200, headers, JSON.stringify({
    name, 'dist-tags': { latest: version, next: version },
    versions: { [version]: pkg(name, { dist: { tarball: at + name + '/-/pkg.tgz' }, ...extra }) },
  })]
  let direct = 0
  let failed = 0
  let protection = 0
  let count = 0
  const execute = async (original, raw, plan, options, adjust) => {
    reset()
    const project = await prepare(join(root, 'npx'), [raw])
    const local = join(root, 'src')
    mkdirSync(local)
    writeFileSync(join(local, 'package.json'), JSON.stringify(pkg('f', {
      scripts: { prepare: 'echo failed > hook' },
    })))
    const opts = { cache, path: project.path, registry: base, fetchRetries: 0, audit: false, ...options }
    const add = [raw]
    const begin = Date.now()
    let value
    const record = await run(original, plan, async () => {
      let rows
      if (original) {
        const tree = await new Arborist(opts).buildIdealTree({ ...opts, add })
        rows = projection(tree)
      } else {
        rows = await solve('exec.ideal', adjust ? adjust(project) : project, add, opts)
      }
      value = rows.map(fields)
      return Buffer.from(JSON.stringify(value))
    }, capture)
    normalize(record.side, begin, Date.now())
    assert(!Object.keys(record.side).some(path => path.endsWith('/hook')))
    assert.equal(record.rest, 0, brief(record.error))
    return { record, value }
  }

  const pair = async (raw, plan, opts = {}, expected) => {
    const { record: a, value: before } = await execute(true, raw, plan, opts)
    const { record: b, value: now } = await execute(false, raw, plan, opts)
    const same = (x, y) => assert.deepStrictEqual(x, y, brief({ direct, raw, opts, x, y }))
    same(b.wire, a.wire)
    same(b.error?.own.code, expected)
    same(a.error?.own.code, expected)
    if (expected) {
      failed++
    } else {
      assert(!a.error && !b.error, brief({ a: a.error, b: b.error }))
      same(now, before)
      same(b.ok, a.ok)
      count += now.length
    }
    same(b.side, a.side)
    direct++
  }

  for (const name of ['p', '@s/x']) {
    const auth = { ['//' + new URL(base).host + '/r/:_authToken']: 'synthetic-only' }
    for (const spec of ['@1.0.0', '@^1', '@next', '']) {
      for (const flags of [{}, { preferOnline: true }, { preferOffline: true }, auth,
        { userAgent: 'exec-test' }, { ignoreScripts: true }, { headers: { 'x-test': 'hello' } },
        { strictAllowScripts: true }, { lockfileVersion: 2 }]) {
        await pair(name + spec, spec === '@next' ? [doc(name), doc(name)] : [doc(name)], flags)
      }
    }
    for (const type of ['dependencies', 'optionalDependencies', 'peerDependencies']) {
      await pair(name + '@1.0.0', [doc(name, { [type]: { y: '^1' } }), doc('y')])
    }
    await pair(name + '@4.0.0', [doc(name)], {}, 'ETARGET')
    await pair(name, [], { offline: true }, 'ENOTCACHED')
    await pair(name + '@1.0.0', [[404, {}, '{"error":"absent"}']], {}, 'E404')
    await pair(name + '@1.0.0', [[401, {}, '{"error":"denied"}']], {}, 'E401')
  }
  const alternate = second + '/scoped/'
  const scoped = { '@s:registry': alternate, ['//' + new URL(second).host + '/scoped/:_authToken']: 'scope-only' }
  await pair('@s/x@1.0.0', [doc('@s/x', {}, alternate)], scoped)
  await pair('p@1.0.0', [doc('p', { dependencies: { '@s/x': '*' } }), doc('@s/x', {}, alternate)], scoped)
  for (const flags of [{}, { ignoreScripts: true }, { installLinks: true }]) {
    await pair('file:' + join(root, 'src'), [], flags)
  }

  const deny = async (raw, expected, options, adjust) => {
    const { record: result } = await execute(false, raw, [], options, adjust)
    assert.deepStrictEqual(result.wire, [])
    assert.equal(result.error?.own.code, expected, brief(result))
    protection++
  }
  await deny('p', 'ENOTSUP', { audit: true })
  await deny('p', 'EUNSAFECACHE', {}, p => ({ ...p, path: root }))
  await deny('p', 'EAPIPROTOCOL', {}, p => ({ ...p, key: [join(root, 'npx'), ['p'], ['q']] }))
  await deny('p', 'EALLOWREGISTRY', { allowRegistry: 'none' })
  await deny('git+http://127.0.0.1:9/unused.git', 'ENOTSUP', { allowGit: 'all' })
  for (const registry of ['file:/p', 'https://a:b@host.invalid/', base + '?secret', base + '#frag']) {
    await deny('p', 'ERR_INVALID_URL', { registry })
  }
  const secret = 'synthetic-credential-only'
  const config = { registry: base, cache, forceAuth: { token: secret },
    headers: { 'x-private': secret }, otp: secret, key: secret }
  const policy = settings(config)
  assert(!JSON.stringify(policy).includes(secret))
  const load = reader(config, policy)
  for (const scope of [null, base, alternate]) {
    const row = await run(false, scope === alternate ? [] : [doc('p')], async () => {
      const res = await load(second + '/p', scope, { 'pacote-version': '22.0.1', 'pacote-req-type': 'packument' })
      assert.equal(res.status, 200)
      return res.body
    }, capture)
    if (scope === alternate) {
      assert.equal(row.error.own.code, 'EAPIPROTOCOL')
      assert.equal(row.wire.length, 0)
    } else {
      assert(row.ok)
      assert.equal(row.wire.length, 1)
      assert(!row.wire[0].headers.includes(secret))
      assert(!JSON.stringify(row.wire[0]).includes(secret))
    }
    protection++
  }
  console.log(JSON.stringify({ direct, failed, entries: count, protection }))
}
suite('exec-solve.jsonl', check).catch(err => { console.error(err); process.exitCode = 1 })
