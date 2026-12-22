'use strict'

const assert = require('node:assert/strict')
const { mkdirSync, writeFileSync } = require('node:fs')
const { join, resolve } = require('node:path')
const { pathToFileURL } = require('node:url')
const { execFileSync } = require('node:child_process')
const { suite, payload, sri, brief } = require('./archive-http.cjs')
const { root, cache, reset, capture, normalize, make } = require('./archive-files.cjs')
const { settled } = require('./archive-cache.cjs')
const { request } = require('../../workspaces/exec-match.cjs')
const manifest = require('../../workspaces/exec-manifest.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const npm = process.argv[2]
const originalManifest = require(join(npm, 'node_modules/pacote')).manifest
const npa = require(join(npm, 'node_modules/npm-package-arg'))
const pack = require(join(npm, 'workspaces/libnpmpack'))

const check = async (origin, foreign, run) => {
  const version = '1.0.0'
  const name = '@s/demo'
  const bytes = await make(pack, version)
  const cwd = process.cwd()
  const url = origin + '/r/demo.tgz'
  const folder = join(root, 'pkg')
  const repo = resolve('repo')
  const source = 'git+' + pathToFileURL(repo)
  process.env.GIT_CONFIG_NOSYSTEM = '1'
  process.env.GIT_ALLOW_PROTOCOL = 'file'
  const git = (...args) => execFileSync('/usr/bin/git', args, { cwd: repo })
  const pkg = { name, version, bin: './test.js', _id: 'other', resolved: foreign, claim: 'bogus', hint: {},
    scripts: { prepare: 'echo failed > proof-of-execution' } }
  mkdirSync(repo)
  git('init', '-q', '-b', 'main')
  writeFileSync(join(repo, 'package.json'), JSON.stringify(pkg))
  git('add', 'package.json')
  git('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-qm', 'one')
  const commit = git('rev-parse', 'HEAD').toString().trim()
  const doc = (fields = {}) => [200, {}, JSON.stringify({
    name, 'dist-tags': { latest: version, next: version },
    versions: { [version]: { name, version, bin: './test.js',
      dist: { tarball: url, integrity: sri('sha512', bytes) }, ...fields } },
  })]
  const execute = async (original, raw, options, plan, local, path, direct) => {
    reset()
    mkdirSync(folder)
    writeFileSync(join(root, 'x.tgz'), bytes)
    writeFileSync(join(folder, 'package.json'), typeof local === 'string' ? local : JSON.stringify(local))
    const opts = Object.freeze({ registry: origin + '/r/', retry: { retries: 0 },
      ...direct ? { allowDirectory: 'all' } : { preferOnline: true, _isRoot: true }, ...options })
    const start = Date.now()
    const result = await run(original, plan, async () => {
      process.chdir(root)
      try {
        const spec = direct ? raw : original ? npa(raw, path) : request(raw, path)
        const item = await (original ? originalManifest : manifest)(spec, opts)
        const { name, version, bin, _id, _resolved, _from } = item
        if (_resolved?.startsWith('git+file:')) {
          await settled(join(opts.cache || resolve(cwd, 'home/.npm/_cacache'), 'tmp'),
            resolve(cwd, 'git-residual.jsonl'), original)
        }
        if (!original) {
          assert(Object.isFrozen(item))
          if (!direct) {
            const value = await call('exec.add', [spec.context, { name, version, _id, _from }])
            assert.equal(value, spec.registry ? _id : _from)
          }
        }
        return Buffer.from(JSON.stringify({ name, version, bin, _id, _resolved, _from }))
      } finally {
        process.chdir(cwd)
      }
    }, capture)
    normalize(result.side, start, Date.now())
    assert(!Object.keys(result.side).some(key => key.endsWith('proof-of-execution')))
    return result
  }

  let direct = 0
  let failed = 0
  let protection = 0
  let contrasts = 0
  const pair = async (raw, options = {}, recipe = [], failure = false, local = pkg, path = '.', probe = false) => {
    const run = original => execute(original, raw, options, recipe, local, path, probe)
    const a = await run(true)
    const b = await run(false)
    assert.deepStrictEqual(b, a, brief({ direct, raw, options, a, b }))
    assert.equal(a.rest, 0)
    assert.equal(!!a.error, failure, brief({ raw, options, a }))
    direct++
    failed += failure
  }
  for (const local of [pkg, {}, { name }, { version }, { name, version, bin: ['one', 'two'] },
    { name, version, bin: { foo: 'a', bar: './a' } }, { name, version, bin: { demo: '../file' } }]) {
    for (const path of [folder, './pkg', 'file:pkg']) {
      await pair(path, {}, [], false, local, '.', true)
      await pair(path, {}, [], false, local)
    }
    await pair('file:.', {}, [], false, local, folder)
  }
  for (const raw of [folder, './pkg']) {
    await pair(raw, { allowDirectory: 'none' }, [], true)
    await pair(raw, { allowDirectory: 'root' })
    await pair(raw, {}, [], true, '{')
  }
  for (const raw of ['./x.tgz', 'file:x.tgz', join(root, 'x.tgz'), url]) {
    for (const options of [{}, { offline: false }, { integrity: sri('sha512', bytes) }]) {
      await pair(raw, options, raw === url ? [payload(bytes)] : [])
    }
    await pair(raw, { allowFile: 'none', allowRemote: 'none' }, [], true)
  }
  for (const spec of [name, name + '@next', name + '@*', name + '@^1', name + '@' + version,
    'alias@npm:' + name, 'tool@npm:' + name + '@1']) {
    for (const options of [{}, { fullMetadata: true }, { cache }, { before: new Date('2025-01-01') }]) {
      await pair(spec, options, [doc()])
    }
    await pair(spec, { allowRegistry: 'none' }, [], true)
    for (const fields of [{ name: 'bad' }, { _id: 'wrong' }, { version: '9.0.0' }]) {
      for (const flags of [{ verifySignatures: true }, { verifyAttestations: true }]) {
        await pair(spec, flags, [doc(fields)], true)
      }
      // Without a signature or attestation check pacote will accept
      // identity changes. Pin both observed behaviors independently.
      const sample = original => execute(original, spec, {}, [doc(fields)], pkg, '.', false)
      const a = await sample(true)
      const b = await sample(false)
      assert.equal(a.rest, 0)
      assert.equal(b.rest, 0)
      assert.deepStrictEqual(a.wire, b.wire)
      assert.deepStrictEqual(a.side, b.side)
      assert.deepStrictEqual(a.events, b.events)
      const first = JSON.parse(Buffer.from(a.ok.bytes, 'base64'))
      assert.equal(first.name, fields.name || name)
      assert.equal(first.version, fields.version || version)
      assert.equal(first._id, first.name + '@' + first.version)
      assert.equal(first._resolved, url)
      assert.equal(b.error.own.code, 'EMANIFESTMISMATCH')
      contrasts++
    }
  }
  for (const suffix of ['', '#main', '#' + commit]) {
    for (const options of [{}, { cache }, { ignoreScripts: true }]) {
      await pair(source + suffix, options)
    }
  }
  for (const raw of [folder, './pkg', './x.tgz', 'file:pkg']) {
    const outcome = await run(false, [], async () => {
      const fake = { ...request(raw, root), raw: url, type: 'remote', fetchSpec: url, registry: true }
      const item = await manifest(fake, { allowRemote: 'all', allowDirectory: 'none', allowFile: 'none' })
      assert.fail(brief(item))
    }, capture)
    assert.equal(outcome.error.own.code, raw === './x.tgz' ? 'EALLOWFILE' : 'EALLOWDIRECTORY')
    assert.deepStrictEqual(outcome.wire, [])
    protection++
  }
  console.log(JSON.stringify({ direct, failed, protection, contrasts }))
}
suite('exec-manifest.jsonl', check).catch(err => { console.error(err); process.exitCode = 1 })
