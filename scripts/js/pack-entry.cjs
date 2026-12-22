'use strict'

const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')
const { createHash } = require('node:crypto')
const { setImmediate: tick } = require('node:timers/promises')
const { appendFileSync, mkdirSync, readdirSync, writeFileSync } = require('node:fs')
const { resolve, join } = require('node:path')
const { pathToFileURL } = require('node:url')
const { suite, payload, brief, sri } = require('./archive-http.cjs')
const { root, out, cache, reset, capture, normalize, make } = require('./archive-files.cjs')
const upstream = require(join(process.argv[2], 'workspaces/libnpmpack'))
const npa = require(join(process.argv[2], 'node_modules/npm-package-arg'))
const pack = require('../../workspaces/libnpmpack')

// Keep a separate observation immediately on settlement. Pacote can
// resolve its promise before cacache finishes removing the Git clone.
// Drain outstanding asynchronous filesystem work on both sides before
// taking the complete tree (including tmp) for strict comparison.
const settled = async (tmp, log, original) => {
  const clones = readdirSync(tmp)
  appendFileSync(log, JSON.stringify({ original, tmp, clones }) + '\n')
  for (const name of clones) {
    assert(original)
    assert.match(name, /^git-clone[A-Za-z0-9]{6}$/)
  }
  const start = Date.now()
  do {
    await tick()
    assert(Date.now() - start < 10000)
  } while (process.getActiveResourcesInfo().some(r => r.startsWith('FSReq')))
  assert.deepStrictEqual(readdirSync(tmp), [])
}

const packageTimes = (files, start, end) => {
  for (const [name, record] of Object.entries(files)) {
    if (name.includes('/index-v5/') && record[1] !== null) {
      const [head, ...rows] = Buffer.from(record[1], 'base64').toString().split('\n')
      assert.equal(head, '')
      assert.ok(rows.length)
      record[1] = rows.map(row => {
        const [hash, data] = row.split('\t')
        assert.equal(row, hash + '\t' + data)
        assert.equal(createHash('sha1').update(data).digest('hex'), hash)
        const entry = JSON.parse(data)
        assert.equal(data, JSON.stringify(entry))
        assert(entry.key.startsWith('pacote:tarball:'))
        assert(Number.isSafeInteger(entry.time) && entry.time >= start && entry.time <= end)
        return data.replace('"time":' + entry.time, '"time":0')
      })
    }
  }
}

const check = async (origin, foreign, run) => {
  const bytes = await make(upstream, '1.0.0')
  const good = payload(bytes)
  const tarball = origin + '/r/x.tgz'
  const dist = { tarball, integrity: sri('sha512', bytes) }
  const name = '@s/demo'
  const version = '1.0.0'
  const pkg = { name, version, dist }
  const doc = [200, {}, JSON.stringify({ name, 'dist-tags': { latest: version }, versions: { [version]: pkg } })]
  const cwd = process.cwd()
  const folder = join(root, 'pkg')
  const base = { registry: origin + '/r/', retry: { retries: 0 }, packDestination: out }
  const repo = resolve('git')
  const url = 'git+' + pathToFileURL(repo)
  mkdirSync(repo)
  process.env.GIT_CONFIG_NOSYSTEM = '1'
  process.env.GIT_ALLOW_PROTOCOL = 'file'
  const git = (...args) => execFileSync('/usr/bin/git', args, { cwd: repo })
  git('init', '-q', '-b', 'main')
  writeFileSync(join(repo, 'package.json'), JSON.stringify({ name, version }))
  git('add', 'package.json')
  git('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-qm', 'package')
  const id = git('rev-parse', 'HEAD').toString().trim()
  const marker = `echo "$npm_lifecycle_event" >> hooks`
  const scripts = { prepack: marker, prepare: marker, postpack: marker }
  const pre = original => {
    reset()
    mkdirSync(folder)
    writeFileSync(join(folder, 'package.json'), JSON.stringify({ name, version, scripts }))
    writeFileSync(join(root, 'p.tgz'), bytes)
    return original ? upstream : pack
  }
  let direct = 0
  let failed = 0
  let writes = 0
  let protection = 0
  const execute = async (original, spec, options, plan) => {
    const fn = pre(original)
    const opts = Object.freeze({ ...base, ...options })
    const start = Date.now()
    const result = await run(original, plan, async () => {
      process.chdir(root)
      try {
        if (spec === undefined) {
          process.chdir(folder)
        }
        const output = await fn(spec, opts)
        if (output.resolved.startsWith('git+file:')) {
          const tmp = join(opts.cache || resolve(cwd, 'home/.npm/_cacache'), 'tmp')
          await settled(tmp, resolve(cwd, 'git-residual.jsonl'), original)
        }
        return output
      } finally {
        process.chdir(cwd)
      }
    }, capture)
    if (opts.cache) {
      packageTimes(result.side, start, Date.now())
    } else {
      normalize(result.side, start, Date.now())
    }
    return result
  }
  const pair = async (spec, opts = {}, plan = [], failure = false) => {
    const a = await execute(true, spec, opts, plan)
    const b = await execute(false, spec, opts, plan)
    assert.deepStrictEqual(b, a, brief({ direct, spec, opts, a, b }))
    assert.equal(!!a.error, failure, brief({ direct, spec, opts, a }))
    assert.equal(a.rest, 0)
    assert.equal(a.wire.length, plan.length)
    if (failure) {
      failed++
    } else if (opts.dryRun === false) {
      assert.equal(a.side['project/out/s-demo-1.0.0.tgz'][1], a.ok.bytes)
      writes++
    }
    direct++
  }
  assert.equal(pack.name, upstream.name)
  assert.equal(pack.length, upstream.length)
  for (const opts of [{}, { dryRun: true }, { dryRun: false }, { dryRun: 0 }, { dryRun: 'false' },
    { ignoreScripts: true }, { allowDirectory: 'none', allowRemote: 'none' }]) {
    for (const arg of [undefined, './pkg', 'file:./pkg', folder, { raw: './pkg' },
      { name: 'named', rawSpec: './pkg' }, { name: '@s/x', rawSpec: 'file:.', where: folder },
      { raw: { raw: '../pkg' }, where: './nested' }, { raw: './pkg', where: root }, npa('file:./pkg', root)]) {
      await pair(arg, opts)
    }
    for (const arg of ['p.tgz', './p.tgz', { raw: 'file:./p.tgz' },
      { name: 'named', rawSpec: './p.tgz', where: root }, npa('file:./p.tgz', root)]) {
      await pair(arg, opts)
    }
    for (const arg of [name, name + '@^1', 'alias@npm:@s/demo@1', { raw: name },
      { name, rawSpec: 'latest' }, npa(name + '@1')]) {
      await pair(arg, opts, [doc, good])
    }
    if (!opts.allowRemote) {
      for (const arg of [tarball, { raw: tarball }, npa(tarball), { name, rawSpec: tarball }]) {
        await pair(arg, opts, [good, good])
      }
    }
    for (const arg of [url, url + '#' + id, npa(url), { raw: url + '#main' }, { name, rawSpec: url }]) {
      await pair(arg, opts)
    }
  }
  for (const spec of [null, 1, true, {}, [], { raw: null }, { raw: {} }, { raw: false },
    { name: 'invalid name', rawSpec: 'file:.' }, { name: 7, rawSpec: './pkg' }, { name: 'p', rawSpec: true },
    { raw: './pkg', where: 3 }, { raw: 'alias@./pkg', where: true },
    { name: '@s/p', rawSpec: 'file:./p.tgz', where: {} }, { raw: 'file:./absent' }, './missing.tgz', 'ftp://host/path',
    'a@npm:./local', 'a@npm:b@npm:c', 'space inside@2']) {
    await pair(spec, {}, [], true)
  }
  for (const [arg, key] of [[url, 'allowGit'], [name, 'allowRegistry'], ['p.tgz', 'allowFile'],
    [tarball, 'allowRemote']]) {
    for (const spec of [arg, { raw: arg }, npa(arg, root)]) {
      await pair(spec, { [key]: 'none' }, [], true)
    }
  }
  for (const arg of ['./pkg', url, 'p.tgz', name, tarball]) {
    await pair(arg, { before: '2000-01-01' }, [], true)
  }
  for (const arg of ['./pkg', 'p.tgz', url]) {
    await pair(arg, { cache, ignoreScripts: true, dryRun: false })
  }
  const cycle = {}
  cycle.raw = cycle
  const invalid = [
    [cycle, {}, 'RangeError'], [{ raw: './pkg\u0000' }, {}, 'EAPIPROTOCOL'],
    [{ raw: './pkg', where: 'x\u0000' }, {}, 'EAPIPROTOCOL'],
    [{ raw: name, registry: false, fetchSpec: './pkg', type: 'directory' }, { allowRegistry: 'none' }, 'EALLOWREGISTRY'],
    [{ raw: url, type: 'registry' }, { allowGit: 'none' }, 'EALLOWGIT'],
    [{ raw: tarball, type: 'file' }, { allowRemote: 'none' }, 'EALLOWREMOTE'],
  ]
  for (const [spec, opts, code] of invalid) {
    const result = await execute(false, spec, opts, [])
    assert.equal(result.error.own.code || result.error.type || result.error.name, code)
    assert.deepStrictEqual(result.wire, [])
    assert(!result.side['project/pkg/hooks'])
    ++protection
  }
  console.log(JSON.stringify({ direct, failed, writes, protection }))
}

suite('entry.jsonl', check).catch(e => { console.error(e); process.exitCode = 1 })
