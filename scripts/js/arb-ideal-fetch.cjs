'use strict'

// Compare the same parsed requests used by build-ideal-tree with pacote.
// A fresh document and cache are created for each side of every read.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { createRequire } = require('node:module')
const { execFileSync } = require('node:child_process')
const { join, resolve } = require('node:path')
const { pathToFileURL } = require('node:url')
const { old, run } = require('./arb-live.cjs')
const { write, files } = require('./arb-tree.cjs')
const { make } = require('./archive-files.cjs')
const { sri } = require('./archive-http.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { send } = require('../../workspaces/binary.cjs')
const own = require('../../workspaces/arb-spec.cjs')
const native = require('../../workspaces/arb-ideal-fetch.cjs')
const ref = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))
const original = ref('pacote')
const npa = ref('npm-package-arg')
const registry = 'https://registry.test/'
const project = resolve('project')
const cache = resolve('temp-cache')
const version = '1.0.0'
const pkg = {
  name: 'demo', version, main: 'lib/index.js', dependencies: { a: '^1', both: '*' },
  devDependencies: { dev: 'latest' }, optionalDependencies: { both: '^2' },
  peerDependencies: { peer: '1' }, peerDependenciesMeta: { peer: { optional: true } },
  bundleDependencies: ['a'], funding: 'https://example.test', bin: './cli.js',
  scripts: { test: 'true', invalid: 1 }, arbitrary: { nested: [1, 2, false, null] },
  _resolved: 'file:./discarded', _from: 'discarded', resolved: 'keep', hint: 'keep',
}
const text = JSON.stringify(pkg, null, '\t').replaceAll('\n', '\r\n')
const repo = write(join(project, 'repo'), { 'package.json': text, 'cli.js': '' })
const git = (...args) => execFileSync('/usr/bin/git', args, { cwd: repo }).toString().trim()
git('init', '-q', '-b', 'main')
git('add', '.')
git('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-qm', 'fixture')
const gitURL = 'git+' + pathToFileURL(repo)
const commit = git('rev-parse', 'HEAD')
const inspect = pkg => [pkg, Object.getOwnPropertySymbols(pkg).map(s => [Symbol.keyFor(s), pkg[s]])]
const request = (spec, extra) => async (api, effects) => {
  const [name, raw] = spec
  const reader = api === native ? own : npa
  const arg = name ? reader.resolve(name, raw, project)
    : (api === native ? reader.parse : reader)(raw, project)
  const dist = { tarball: registry + 'demo.tgz', integrity: sri('sha512', 'demo') }
  const entry = { ...structuredClone(pkg), dist }
  const doc = { name: 'demo', 'dist-tags': { latest: version },
    time: { [version]: '2020-01-01T00:00:00.000Z' }, versions: { [version]: entry } }
  const key = (extra.fullMetadata || extra.before ? 'full:' : 'corgi:') + registry + 'demo'
  const packumentCache = new Map([[key, doc]])
  const opts = { where: project, registry, packumentCache, cache,
    ignoreScripts: true, offline: true, retry: { retries: 0 }, ...extra }
  fs.rmSync(cache, { recursive: true, force: true })
  const before = files(project)
  try {
    const result = await api.manifest(arg, opts)
    effects.push([result === entry, result.dist === dist, result.dependencies === entry.dependencies])
    return inspect(result)
  } finally {
    effects.push([Array.from(packumentCache), arg.raw, arg.rawSpec, arg.fetchSpec])
    assert.deepEqual(files(project), before)
  }
}

const tests = async (compare, protect) => {
  const bytes = await make(old('libnpmpack'), version)
  fs.writeFileSync(join(project, 'demo.tgz'), bytes)
  write(join(project, 'invalid'), { 'package.json': '{' })
  for (const type of ['registry', 'directory', 'file', 'git', 'remote']) {
    const raw = {
      registry: '1', directory: 'file:./repo', file: './demo.tgz',
      git: gitURL + '#main', remote: registry + 'other.tgz',
    }[type]
    const key = 'allow' + type[0].toUpperCase() + type.slice(1)
    for (const policy of ['none', 'root']) {
      for (const _isRoot of [true, false]) {
        const out = await compare(request(['demo', raw], { [key]: policy, _isRoot }))
        if (policy === 'none' || !_isRoot) {
          assert.equal(out.state.error.name, 'Error')
        } else if (type === 'remote') {
          assert.equal(out.state.error.name, 'Error')
          assert.equal(out.state.error.properties[0], 'NotCachedError')
          assert.equal(out.state.error.properties[1][0][3][1], 'ENOTCACHED')
        } else {
          assert.ok(out.state.value)
        }
      }
    }
  }
  for (const fullMetadata of [true, false]) {
    for (const raw of ['demo', 'demo@1', 'demo@*', 'demo@latest', 'demo@1.0.0', 'alias@npm:demo@1',
      'demo@2', 'alias@npm:demo@2']) {
      for (const extra of [{}, { before: new Date('2021-01-01') }, { avoid: '*' }]) {
        const out = await compare(request([null, raw], { fullMetadata, ...extra }))
        assert.equal(!!out.state.error, raw.endsWith('@2'))
      }
    }
  }
  for (const name of [null, 'demo']) {
    for (const raw of ['./repo', 'file:./repo', repo]) {
      for (const integrity of [null, 'invalid', 'sha1-YWJj', sri('sha512', 'other')]) {
        assert.ok((await compare(request([name, raw], { integrity }))).state.value)
      }
    }
    for (const raw of ['./demo.tgz', 'file:./demo.tgz', join(project, 'demo.tgz')]) {
      assert.ok((await compare(request([name, raw], {}))).state.value)
    }
    for (const raw of [gitURL, gitURL + '#main', gitURL + '#' + commit]) {
      assert.ok((await compare(request([name, raw], {}))).state.value)
    }
    for (const raw of ['./absent', './missing.tgz', './invalid']) {
      assert.ok((await compare(request([name, raw], {}))).state.error)
    }
    for (const integrity of [sri('sha512', bytes), sri('sha1', bytes)]) {
      const out = await compare(request([name, './demo.tgz'], { integrity, preferOnline: true }))
      assert.ok(out.state.value)
    }
  }
  const input = ['/', '/', '', null, './demo.tgz', {}, true]
  for (const data of [null, [], [...input, 0], input.slice(0, 6), ['/', '/', '', null, 'a\0b', {}, true]]) {
    const out = await protect(() => call('arb.idealFetch', data))
    assert.ok(out.state.error)
  }
  for (const [key, args, bytes] of [['arb.gitManifest', [], Buffer.alloc(0)],
    ['arb.gitManifest', ['pack.gitStore', null], Buffer.of(1)],
    ['arb.gitManifest', ['pack.gitNetwork', []], Buffer.alloc(0)],
    ['arb.idealArchive', null, Buffer.from('not an archive')]]) {
    const out = await protect(() => send(key, args, bytes))
    assert.ok(out.state.error)
  }
}

run('arb-ideal-fetch', 'ideal-fetch', native, tests, original)
