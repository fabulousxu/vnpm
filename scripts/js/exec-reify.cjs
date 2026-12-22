'use strict'

// libnpmexec's cache install, including the files that a subsequent loadActual sees.
const assert = require('node:assert/strict')
const { join, relative } = require('node:path')
const { createHash } = require('node:crypto')
const fs = require('node:fs')
const { suite, brief, payload, sri } = require('./archive-http.cjs')
const { root, cache, reset, captureLinked, normalize } = require('./archive-files.cjs')
const { run: invoke } = require('../../workspaces/exec-transport.cjs')
const prepare = require('../../workspaces/exec-cache.cjs')
const Arborist = require(join(process.argv[2], 'workspaces/arborist'))
const pack = require(join(process.argv[2], 'workspaces/libnpmpack'))

const version = '1.0.0'
const pkg = (name, extra) => ({ name, version, bin: { tool: 'cmd.js' }, ...extra })
const source = (dir, manifest) => {
  fs.mkdirSync(dir, { recursive: true })
  fs.writeFileSync(join(dir, 'package.json'), JSON.stringify(manifest))
  fs.writeFileSync(join(dir, 'cmd.js'), '#!/bin/sh\necho tool\n')
}
const archive = async manifest => {
  const dir = join(process.cwd(), 'src')
  source(dir, manifest)
  return Buffer.from(await pack(dir, { offline: true, ignoreScripts: true }))
}
const fields = ([location, name, path, realpath, pkgid, isTop, p]) =>
  [location, name, path, realpath, pkgid, isTop, p.name, p.version, p.bin, p.dependencies, p._id, p._from]
const projection = tree => Array.from(tree.inventory.values(), n =>
  [n.location, n.name, n.path, n.realpath, n.pkgid, n.isTop, n.package])

// Local pacote stores both the requested origin and the saved relative
// reference. Neither index entry has HTTP metadata.
const localIndex = (side, path, file, bytes, begin, end) => {
  const missing = new Set([file, relative(path, file)].map(s => 'pacote:tarball:file:' + s))
  for (const [name, item] of Object.entries(side)) {
    if (!name.includes('/index-v5/') || !item[1]) {
      continue
    }
    const [blank, line] = Buffer.from(item[1], 'base64').toString().split('\n')
    const [digest, raw] = line.split('\t')
    assert.equal(blank, '')
    assert.equal(digest, createHash('sha1').update(raw).digest('hex'))
    const { key, time } = JSON.parse(raw)
    assert.equal(missing.delete(key), true)
    assert(Number.isSafeInteger(time) && time >= begin && time <= end)
    const entry = { key, integrity: sri('sha512', bytes), time, size: bytes.length }
    assert.equal(item[1], Buffer.from('\n' + digest + '\t' + JSON.stringify(entry)).toString('base64'))
    item[1] = { ...entry, time: 0 }
  }
  assert.equal(missing.size, 0)
}

const check = async (origin, second, run) => {
  const base = origin + '/r/'
  const local = join(root, 'local')
  const file = join(root, 'local.tgz')
  const doc = (manifest, bytes, at = base, integrity = sri('sha512', bytes)) => {
    const name = manifest.name
    const dist = { tarball: at + name + '/-/pkg.tgz', integrity }
    return [200, {}, JSON.stringify({
      name, 'dist-tags': { latest: version, next: version }, versions: { [version]: { ...manifest, dist } },
    })]
  }
  let direct = 0
  let failed = 0
  let protection = 0
  let count = 0
  let contrasts = 0
  const execute = async (original, raw, plan, options, setup) => {
    reset()
    // bin-links remembers absolute target paths across Arborist instances.
    // Independent fixtures have independent npx roots, equal within a pair.
    const project = await prepare(join(root, 'npx-' + direct + '-' + protection + '-' + contrasts), [raw])
    const path = project.path
    setup?.(path)
    const opts = { cache, path, registry: base, fetchRetries: 0, audit: false, ...options }
    const add = [raw]
    const begin = Date.now()
    const record = await run(original, plan, async () => {
      const rows = original
        ? projection(await new Arborist(opts).reify({ ...opts, save: true, add }))
        : await invoke('exec.reify', project, add, opts)
      return Buffer.from(JSON.stringify(rows.map(fields)))
    }, () => {
      const links = new Map()
      if (raw === 'file:' + local) {
        links.set(join(project.bin, 'tool'), join(local, 'cmd.js'))
      } else if (opts.installStrategy === 'linked') {
        const store = join(path, 'node_modules/.store')
        const entries = fs.readdirSync(store)
        assert.equal(entries.length, 1)
        assert.match(entries[0], /^job@1\.0\.0-[a-zA-Z0-9_-]{22}$/)
        links.set(join(project.bin, 'tool'), join(store, entries[0], 'node_modules/job/cmd.js'))
      }
      return captureLinked(links)
    })
    if (raw === 'file:' + file) {
      localIndex(record.side, path, file, bytes, begin, Date.now())
    } else {
      normalize(record.side, begin, Date.now())
    }
    assert.equal(record.rest, 0, brief({ original, raw, options, error: record.error, wire: record.wire }))
    return { ...record, path }
  }
  const pair = async (raw, plan, options = {}, expected, setup) => {
    const a = await execute(true, raw, plan, options, setup)
    const b = await execute(false, raw, plan, options, setup)
    const same = (x, y) => assert.deepStrictEqual(x, y, brief({ direct, raw, options, x, y }))
    same(b.wire, a.wire)
    if (expected) {
      same(a.error?.own.code, expected)
      same(b.error?.own.code, expected)
      failed++
    } else {
      assert(!a.error && !b.error, brief({ direct, raw, options, a: a.error, b: b.error }))
      same(b.ok, a.ok)
      count += JSON.parse(Buffer.from(b.ok.bytes, 'base64')).length
    }
    for (const k of new Set([...Object.keys(a.side), ...Object.keys(b.side)])) {
      assert.deepStrictEqual(b.side[k], a.side[k], brief({ direct, raw, options, k, a: a.side[k], b: b.side[k] }))
    }
    direct++
  }

  for (const name of ['p', '@s/x']) {
    const manifest = pkg(name)
    const bytes = await archive(manifest)
    const meta = doc(manifest, bytes)
    const body = payload(bytes)
    const auth = { ['//' + new URL(base).host + '/r/:_authToken']: 'synthetic-only' }
    for (const spec of ['@1.0.0', '@^1', '@next', '']) {
      for (const flags of [{}, { preferOnline: true }, { preferOffline: true }, auth,
        { userAgent: 'exec-test' }, { ignoreScripts: true }, { headers: { 'x-test': 'hello' } },
        { strictAllowScripts: true }, { lockfileVersion: 2 }, { packageLock: false },
        { binLinks: false }, { installStrategy: 'nested' }, { savePrefix: '~' }]) {
        await pair(name + spec, spec === '@next' ? [meta, meta, body] : [meta, body], flags)
      }
    }
    await pair(name + '@4.0.0', [meta], {}, 'ETARGET')
    await pair(name, [], { offline: true }, 'ENOTCACHED')
    await pair(name + '@1.0.0', [[404, {}, '{"error":"absent"}']], {}, 'E404')
    await pair(name + '@1.0.0', [meta, [404, {}, '{"error":"gone"}']], {}, 'E404')
    if (name.startsWith('@')) {
      const scope = second + '/scoped/'
      const scoped = { '@s:registry': scope, ['//' + new URL(second).host + '/scoped/:_authToken']: 'scope-only' }
      await pair(name + '@1.0.0', [doc(manifest, bytes, scope), body], scoped)
    }
  }

  const manifest = pkg('local')
  const bytes = await archive(manifest)
  for (const opts of [{}, { binLinks: false }, { ignoreScripts: true }, { lockfileVersion: 2 }]) {
    await pair('file:' + local, [], opts, undefined, () => source(local, manifest))
    await pair('file:' + file, [], opts, undefined, () => fs.writeFileSync(file, bytes))
  }
  const scripted = pkg('job', { hasInstallScript: true, scripts: {
    preinstall: 'echo before >> hook', install: 'echo install >> hook', postinstall: 'echo after >> hook',
  } })
  const scriptBytes = await archive(scripted)
  const scripts = [doc(scripted, scriptBytes), payload(scriptBytes)]
  const addScript = 'job@1.0.0'
  for (const options of [{}, { allowScripts: { job: true } }, { dangerouslyAllowAllScripts: true },
    { ignoreScripts: true }, { allowScripts: { job: false } }, { strictAllowScripts: true, ignoreScripts: true },
    { strictAllowScripts: true, allowScripts: { job: true } }]) {
    await pair(addScript, scripts, options)
  }

  const clean = record => {
    const path = relative(process.cwd(), record.path) + '/'
    assert.deepStrictEqual(Object.keys(record.side).filter(k => k.startsWith(path)), [])
  }
  for (const allowScripts of [{}, { job: 'true' }, { 'job@1.0.1': true }]) {
    const record = await execute(false, addScript, scripts.slice(0, 1), { strictAllowScripts: true, allowScripts })
    assert.equal(record.error?.own.code, 'ESTRICTALLOWSCRIPTS', brief(record))
    assert.equal(record.wire.length, 1)
    clean(record)
    protection++
  }
  // A script omitted by both the registry and the archive's install
  // marker stays out of the queue even in strict mode (P8 bindcase).
  const inert = await archive(pkg('job', { scripts: scripted.scripts }))
  await pair(addScript, [doc(pkg('job'), inert), payload(inert)], { strictAllowScripts: true })
  const undeclared = doc(pkg('job'), scriptBytes)
  const late = await execute(false, addScript, [undeclared, payload(scriptBytes)], { strictAllowScripts: true })
  assert.equal(late.error?.own.code, 'ESTRICTALLOWSCRIPTS', brief(late))
  clean(late)
  protection++

  for (const options of [{}, { allowScripts: { job: true } }, { dangerouslyAllowAllScripts: true }]) {
    const unannounced = await execute(false, addScript, [undeclared, payload(scriptBytes)], options)
    assert(unannounced.ok, brief(unannounced.error))
    assert(!Object.keys(unannounced.side).some(k => k.endsWith('/hook')))
    protection++
  }
  for (const installStrategy of ['hoisted', 'linked']) {
    for (const approve of [false, true]) {
      const ready = await execute(false, addScript, scripts, {
        installStrategy, dangerouslyAllowAllScripts: approve,
      }, path => {
        const cmd = 'echo root > root-hook'
        const hooks = { preinstall: cmd, install: cmd, postinstall: cmd, dependencies: cmd }
        fs.writeFileSync(join(path, 'package.json'), JSON.stringify({ name: 'cache', version, scripts: hooks }))
      })
      assert(ready.ok, brief(ready.error))
      assert(!Object.keys(ready.side).some(k => k.endsWith('/root-hook')))
      assert.equal(Object.keys(ready.side).some(k => k.endsWith('/hook')), approve)
      protection++
    }
  }
  const fail = pkg('job', { hasInstallScript: true, scripts: { install: 'echo failure >&2; exit 41' } })
  const broken = await archive(fail)
  const brokenPlan = [doc(fail, broken), payload(broken)]
  const expected = await execute(true, addScript, brokenPlan, { allowScripts: { job: true } })
  const error = await execute(false, addScript, brokenPlan, { allowScripts: { job: true } })
  assert.deepStrictEqual(error.wire, expected.wire)
  for (const key of ['code', 'stderr', 'stdout', 'event', 'script', 'cmd', 'args', 'path', 'signal', 'pkgid']) {
    assert.deepStrictEqual(error.error.own[key], expected.error.own[key], brief({ key, error: error.error,
      expected: expected.error }))
  }
  assert.deepStrictEqual(error.side, expected.side)
  assert.equal(error.error?.own.code, 41, brief(error.error))
  assert.equal(error.error.own.stderr, 'failure')
  assert.equal(error.error.own.event, 'install')
  assert.equal(error.error.own.script, fail.scripts.install)
  clean(error)
  direct++
  failed++

  const repeat = pkg('repeat')
  const archived = await archive(repeat)
  const plan = [doc(repeat, archived), payload(archived)]
  await pair('repeat@1.0.0', plan)
  // The first clean install primes bin-links' process-global set. After
  // removal, another clean install at precisely that path must recreate it.
  const first = await execute(true, 'repeat@1.0.0', plan, {})
  const again = await execute(true, 'repeat@1.0.0', plan, {})
  const current = await execute(false, 'repeat@1.0.0', plan, {})
  assert.deepStrictEqual(current.ok, first.ok)
  assert.deepStrictEqual(again.ok, first.ok)
  assert.deepStrictEqual(current.wire, first.wire)
  assert.deepStrictEqual(again.wire, first.wire)
  assert.deepStrictEqual(current.side, first.side)
  const modules = relative(process.cwd(), join(first.path, 'node_modules'))
  const before = { ...first.side }
  assert.deepStrictEqual(before[modules + '/.bin/tool'], [0o120777, '../repeat/cmd.js'])
  assert.deepStrictEqual(before[modules + '/.bin'], [0o40755, null])
  delete before[modules + '/.bin/tool']
  delete before[modules + '/.bin']
  const cmd = modules + '/repeat/cmd.js'
  assert.equal(before[cmd][0], 0o100755)
  assert.deepStrictEqual(again.side, before)
  // The extra original call has a corresponding independent backend run.
  const recreated = await execute(false, 'repeat@1.0.0', plan, {})
  assert.deepStrictEqual(recreated.ok, current.ok)
  assert.deepStrictEqual(recreated.wire, current.wire)
  assert.deepStrictEqual(recreated.side, current.side)
  count += JSON.parse(Buffer.from(first.ok.bytes, 'base64')).length
  direct++
  contrasts++

  const scoped = pkg('@s/cli')
  const tools = await archive(scoped)
  const secret = 'private-test-token'
  const token = { ['//' + new URL(base).host + '/r/:_authToken']: secret }
  for (const url of [second + '/r/', origin + '/another/']) {
    const refused = await execute(false, '@s/cli@1.0.0', [doc(scoped, tools, url)], token)
    assert.equal(refused.error?.own.code, 'EALLOWREMOTE')
    assert.equal(refused.wire.length, 1)
    protection++
    const record = await execute(false, '@s/cli@1.0.0', [doc(scoped, tools, url), payload(tools)],
      { ...token, allowRemote: 'all' })
    assert(record.ok, brief(record.error))
    assert(record.wire[0].headers.includes('Bearer ' + secret))
    assert(!JSON.stringify(record.wire[1]).includes(secret))
    protection++
  }
  console.log(JSON.stringify({ direct, failed, entries: count, protection, contrasts }))
}

suite('exec-reify.jsonl', check).catch(err => { console.error(err); process.exitCode = 1 })
