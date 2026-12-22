'use strict'

const assert = require('node:assert/strict')
const { mkdirSync, writeFileSync } = require('node:fs')
const { execFileSync } = require('node:child_process')
const { join, resolve } = require('node:path')
const { pathToFileURL } = require('node:url')
const { suite, payload, brief, sri } = require('./archive-http.cjs')
const { root, cache, out, reset, capture, make, normalize } = require('./archive-files.cjs')
const { packageTimes, settled } = require('./archive-cache.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const ours = require('../../workspaces/diff-fetch.cjs')
const fetch = require('../../workspaces/libnpmdiff/lib/tarball.js')
const npm = process.argv[2]
const pack = require(join(npm, 'workspaces/libnpmpack'))
const pacote = require(join(npm, 'node_modules/pacote'))
const tarball = require(join(npm, 'workspaces/libnpmdiff/lib/tarball.js'))
const folder = join(root, 'pkg')
const cwd = process.cwd()
const version = '1.0.0'
const name = '@s/demo'
const check = async (origin, foreign, run) => {
  const bytes = await make(pack, version)
  const changed = await make(pack, '2.0.0')
  const base = { registry: origin + '/r/', retry: { retries: 0 }, packDestination: out }
  const url = origin + '/r/x.tgz'
  const digest = sri('sha512', bytes)
  const good = payload(bytes)
  const doc = (uri = url, integrity = digest) => [200, {}, JSON.stringify({
    name, 'dist-tags': { latest: version },
    versions: { [version]: { name, version, dist: { tarball: uri, integrity } } },
  })]
  const marker = 'echo "$npm_lifecycle_event" >> hooks'
  const scripts = { prepack: marker, prepare: marker, postpack: marker }
  const repo = resolve('git')
  const source = 'git+' + pathToFileURL(repo)
  mkdirSync(repo)
  process.env.GIT_CONFIG_NOSYSTEM = '1'
  process.env.GIT_ALLOW_PROTOCOL = 'file'
  const git = (...args) => execFileSync('/usr/bin/git', args, { cwd: repo })
  git('init', '-q', '-b', 'main')
  writeFileSync(join(repo, 'package.json'), JSON.stringify({ name, version }))
  git('add', 'package.json')
  git('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-qm', 'package')
  const id = git('rev-parse', 'HEAD').toString().trim()
  const execute = async (original, spec, options, recipe, alter) => {
    reset()
    mkdirSync(folder)
    writeFileSync(join(root, 'p.tgz'), bytes)
    writeFileSync(join(folder, 'package.json'), JSON.stringify({ name, version, scripts }))
    const opts = Object.freeze({ ...base, ...options })
    const start = Date.now()
    let seen
    const result = await run(original, recipe, async () => {
      process.chdir(root)
      try {
        const item = original ? await pacote.manifest(spec, { ...opts, _isRoot: true }) :
          await ours.manifest(spec, opts)
        seen = { name: item.name, version: item.version, bin: item.bin }
        if (alter) {
          alter()
        }
        const data = await (original ? tarball : fetch)(item, opts)
        if (data.resolved?.startsWith('git+file:')) {
          const tmp = join(opts.cache || resolve(cwd, 'home/.npm/_cacache'), 'tmp')
          await settled(tmp, resolve(cwd, 'git-residual.jsonl'), original)
        }
        return data
      } finally {
        process.chdir(cwd)
      }
    }, () => ({ seen, files: capture() }))
    const files = result.side.files
    if (opts.cache && !recipe.length) {
      packageTimes(files, start, Date.now())
    } else {
      normalize(files, start, Date.now())
    }
    return result
  }
  let direct = 0
  let failed = 0
  let hooks = 0
  let contrasts = 0
  let protection = 0
  const pair = async (spec, opts = {}, recipe = [], failure = false) => {
    const a = await execute(true, spec, opts, recipe)
    const b = await execute(false, spec, opts, recipe)
    assert.deepStrictEqual(b, a, brief({ direct, spec, opts, a, b }))
    assert.equal(a.rest, 0)
    assert.equal(!!a.error, failure, brief({ direct, spec, opts, a }))
    const marker = a.side.files['project/pkg/hooks']
    if (marker) {
      assert.equal(Buffer.from(marker[1], 'base64').toString(), 'prepare\n')
      hooks++
    }
    assert(!a.side.files['project/proof-of-execution'])
    assert(!Object.keys(a.side.files).some(s => s.startsWith('project/out/')))
    direct++
    failed += failure
  }
  for (const opts of [{}, { ignoreScripts: true }, { cache }, { dryRun: false },
    { allowDirectory: 'none' }, { allowDirectory: 'root' }, { foregroundScripts: true }]) {
    for (const arg of ['./pkg', 'file:pkg', folder, { name: 'p', rawSpec: 'file:pkg' },
      { raw: './pkg' }, { raw: '.', where: folder }]) {
      await pair(arg, opts, [], !!opts.allowDirectory)
    }
  }
  await pair('file:.', { where: folder })
  await pair('file:../pkg', { where: join(root, 'nested') })
  for (const arg of ['./p.tgz', 'file:p.tgz', join(root, 'p.tgz'), { raw: 'p.tgz' }]) {
    for (const opts of [{}, { allowFile: 'all' }, { cache }, { allowFile: 'none' },
      { allowFile: 'root' }, { integrity: digest }, { dryRun: false }]) {
      await pair(arg, opts, [], opts.allowFile === 'root' || opts.allowFile === 'none')
    }
  }
  for (const arg of [name, name + '@1', name + '@' + version, name + '@latest', 'alias@npm:' + name]) {
    for (const opts of [{}, { allowRemote: 'none' }, { cache }, { allowRegistry: 'root' },
      { allowRegistry: 'none' }, { dryRun: false }]) {
      const denied = opts.allowRegistry === 'none'
      await pair(arg, opts, denied ? [] : [doc(), good], denied)
    }
    await pair(arg, {}, [[404, {}, '{}']], true)
    await pair(arg, {}, [doc(), [403, {}, '{"error":"denied"}']], true)
  }
  for (const arg of [url, 'named@' + url]) {
    for (const opts of [{}, { allowRemote: 'none' }, { allowRemote: 'root' }, { dryRun: false }]) {
      await pair(arg, opts, opts.allowRemote === 'none' ? [] : opts.allowRemote ? [good] : [good, good],
        !!opts.allowRemote)
    }
  }
  for (const arg of [source, source + '#main', source + '#' + id]) {
    for (const opts of [{}, { cache }, { allowGit: 'none' }, { allowGit: 'root' }]) {
      await pair(arg, opts, [], !!opts.allowGit)
    }
  }
  for (const arg of ['@', 'ftp://host.tld/a', './missing', './missing.tgz', 5, null, {}]) {
    await pair(arg, {}, [], true)
  }
  for (const [arg, opts, recipe, alter] of [
    ['./p.tgz', {}, [], () => writeFileSync(join(root, 'p.tgz'), changed)],
    [url, {}, [good, payload(changed)]],
    [name, {}, [doc(), payload(changed)]],
    [name, { allowRemote: 'none' }, [doc(), payload(changed)]],
  ]) {
    const a = await execute(true, arg, opts, recipe, alter)
    const b = await execute(false, arg, opts, recipe, alter)
    assert.equal(a.ok.bytes, changed.toString('base64'))
    assert.equal(b.error.own.code, 'EINTEGRITY', brief({ arg, b }))
    assert.deepStrictEqual(b.wire, a.wire)
    assert.equal(a.rest + b.rest, 0)
    assert.deepStrictEqual(b.side, a.side)
    contrasts++
  }
  const privateOpts = { headers: { 'x-private': 'never-forward' } }
  const recipe = [doc(foreign + '/pkg.tgz'), good]
  const old = await execute(true, name, privateOpts, recipe)
  const current = await execute(false, name, privateOpts, recipe)
  assert.deepStrictEqual(old.ok, current.ok)
  assert.equal(old.rest + current.rest, 0)
  assert.equal(current.wire[1].label, 'foreign')
  assert.deepStrictEqual(old.wire[0], current.wire[0])
  assert(old.wire[1].headers.includes('never-forward'))
  assert(!current.wire[1].headers.includes('never-forward'))
  contrasts++
  const denied = { allowScripts: { ['file:' + folder]: false } }
  const a = await execute(true, folder, denied, [])
  const b = await execute(false, folder, denied, [])
  assert(a.side.files['project/pkg/hooks'])
  assert(!b.side.files['project/pkg/hooks'])
  contrasts++
  for (const [kind, raw] of [['registry', folder], ['git', folder], ['file', folder], ['remote', folder],
    ['unsupported', folder], ['directory', url], ['registry', source], ['registry', join(root, 'p.tgz')]]) {
    const data = [root, resolve('home'), raw, kind, {}, {}, false]
    const result = await run(false, [], async () => {
      await call('diff.transfer', data)
      return Buffer.alloc(0)
    }, capture)
    assert.equal(result.error.own.code, 'EDIFFSOURCE')
    protection++
  }
  for (const task of [
    () => fetch({ _resolved: url, _from: name }, { allowRemote: 'none' }),
    async () => {
      const inspected = await ours.manifest(folder, {})
      return fetch({ ...inspected }, {})
    },
    async () => {
      const inspected = await ours.manifest(folder, {})
      assert(Object.isFrozen(inspected))
      return ours.tarball(url, {}, inspected)
    },
  ]) {
    const rejected = await run(false, [], task, capture)
    assert.equal(rejected.error.own.code, 'EDIFFSOURCE')
    assert.deepStrictEqual(rejected.wire, [])
    assert(!rejected.side['project/pkg/hooks'])
    protection++
  }
  console.log(JSON.stringify({ direct, failed, hooks, contrasts, protection }))
}
suite('fetch.jsonl', check).catch(err => { console.error(err); process.exitCode = 1 })
