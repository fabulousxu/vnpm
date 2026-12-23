'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, join } = require('node:path')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const { files, write } = require('./arb-tree.cjs')
const { sri } = require('./archive-http.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const extract = require('../../workspaces/arb-reify-extract.cjs')
const original = createRequire(old.resolve('@npmcli/arborist/lib/arborist/reify.js'))('pacote').extract
const tar = old('tar')
const json = JSON.stringify
const source = resolve('source')
const cache = resolve('cache')
const keep = { marker: 'retained' }
const packageData = {
  name: 'pkg', version: '2.0.0', bin: { fresh: 'bin/cli' },
  scripts: { prepare: 'echo unexpected > ran' }, bundleDependencies: ['dep'],
}
write(join(source, 'package'), {
  'package.json': json(packageData), bin: { cli: 'script' }, 'a.js': 'new', 'alias': ['a.js'],
  node_modules: { dep: { 'package.json': json({ name: 'dep', version: '2.0.0' }),
    lib: { 'dep.js': 'updated' } } },
  '.gitignore': 'ignored', sub: { '.npmignore': 'original', '.gitignore': 'files' },
})
fs.writeFileSync(join(source, 'package/bytes'), Buffer.of(0, 127, 0xff))
fs.chmodSync(join(source, 'package/a.js'), 0o750)
const archive = gzip => {
  const file = join(source, gzip ? 'pkg.tgz' : 'pkg.tar')
  tar.c({ cwd: source, file, gzip, portable: true, sync: true }, ['package'])
  return file
}

const { snapshot, cacheFiles } = require('./arb-package-files.cjs')
const fixture = (index, mask) => {
  const root = write(resolve('case-' + index), { other: keep })
  const name = mask & 1 ? '@org/pkg' : 'pkg'
  const nm = resolve(root, mask & 2 ? 'work/node_modules' : 'node_modules')
  const dest = resolve(nm, name)
  write(nm, { '.bin': { old: 'shim', 'old.ps1': 'ps', unrelated: 'unrelated' } })
  if (mask & 4) {
    write(dest, {
      'package.json': json({ name, bin: { old: 'a.js' }, bundleDependencies: ['dep'] }),
      'a.js': 'old', alias: ['a.js'], folder: { discard: 'removed' },
      node_modules: {
        unrelated: keep, '.bin': { olddep: 'old shim', keep: 'keep' },
        dep: { 'package.json': json({ name: 'dep', bin: { olddep: 'cli' },
          dependencies: { extra: '*' } }), extra: 'discard' },
        extra: { 'package.json': json({ name: 'extra' }) },
      },
    })
    fs.chmodSync(dest, 0o710)
  } else if (mask & 8) {
    write(dest, { node_modules: { dep: { nested: keep }, unrelated: keep } })
    fs.chmodSync(join(dest, 'node_modules'), 0o750)
  }
  return { root, name, dest }
}

const trial = (index, mask, file, options, drain = false) => async (api, effects) => {
  const { root, name, dest } = fixture(index, mask)
  const input = files(source)
  const uri = 'file:' + file
  const spec = name + '@' + uri
  const opts = { cache, offline: true, ignoreScripts: true, preferOnline: true,
    resolved: uri, allowGitIgnore: !!(mask & 8), ...options }
  write(cache, { tmp: {} })
  const start = Date.now()
  try {
    effects.push(snapshot(root))
    return await (api === original ? api(spec, dest, opts) : api({ path: root }, spec, dest, opts))
  } finally {
    effects.push(snapshot(root), cacheFiles(cache, api === original, index, start))
    if (drain) {
      // Keep the return-time observation. Do not reuse this path while
      // the original stream can still have pending writes.
      await new Promise(resolve => process.once('beforeExit', resolve))
      effects.push(snapshot(root), cacheFiles(cache, api === original, index, start))
    }
    assert.deepEqual(files(source), input)
    assert.deepEqual(fs.readdirSync(join(cache, 'tmp')), [])
    fs.rmSync(root, { recursive: true })
    fs.rmSync(cache, { recursive: true })
  }
}

const shared = (index, mask, file, integrity) => async (api, effects) => {
  const { root, name, dest } = fixture(index, mask)
  const uri = 'file:' + file
  const spec = name + '@' + uri
  const input = files(source)
  const opts = { cache: root, integrity, offline: true, ignoreScripts: true, preferOnline: true,
    resolved: uri, allowGitIgnore: !!(mask & 8) }
  write(root, { tmp: {} })
  const start = Date.now()
  try {
    effects.push(snapshot(root))
    const result = await (api === original ? api(spec, dest, opts) : api({ path: root }, spec, dest, opts))
    assert.equal(fs.readFileSync(join(dest, 'a.js'), 'utf8'), 'new')
    assert.equal(fs.readFileSync(join(root, 'other/marker'), 'utf8'), 'retained')
    return result
  } finally {
    effects.push(snapshot(join(root, mask & 2 ? 'work/node_modules' : 'node_modules')),
      cacheFiles(root, api === original, index, start))
    assert.deepEqual(files(source), input)
    assert.deepEqual(fs.readdirSync(join(root, 'tmp')), [])
    fs.rmSync(root, { recursive: true })
  }
}

const tests = async (compare, protect, contrast) => {
  let index = 0
  for (const file of [archive(true), archive(false)]) {
    const integrity = sri('sha512', fs.readFileSync(file))
    for (let mask = 0; mask < 16; mask++) {
      for (const settings of [{}, { umask: 0o027, integrity }, { fmode: 0o600, umask: 0o077 }]) {
        const out = await compare(trial(index++, mask, file, settings))
        assert.ok(out.state.value)
      }
    }
    for (let mask = 0; mask < 16; mask++) {
      const { state } = await compare(shared(index++, mask, file, integrity))
      assert.ok(state.value)
    }
    const rejected = await compare(trial(index++, 0, file, { allowFile: 'none' }))
    assert.ok(rejected.state.error)
    const prior = await compare(trial(index++, 5, file, { allowFile: 'none' }))
    assert.ok(prior.state.error)
    assert.deepEqual(prior.effects[0], prior.effects[1])
    const { js, candidate } = await contrast(trial(index++, 5, file, { integrity: sri('sha512', 'wrong') }, true))
    assert.ok(js.state.error)
    assert.deepEqual(js.state, candidate.state)
    assert.deepEqual(js.logs, candidate.logs)
    assert.deepEqual(js.effects[0], candidate.effects[0])
    assert.notDeepEqual(js.effects[0], js.effects[1])
    assert.deepEqual(candidate.effects[0], candidate.effects[1])
    assert.deepEqual(js.effects[2], candidate.effects[2])
    assert.deepEqual(candidate.effects[0], candidate.effects[3])
    assert.deepEqual(candidate.effects[2], candidate.effects[4])
    assert.deepEqual(js.effects[4], candidate.effects[4])
    assert.notDeepEqual(js.effects[0], js.effects[3])
  }
  const slot = 'node_modules/@org/pkg'
  for (const args of [null, false, [], ['children', [null]], ['clean', slot, [0]]]) {
    const { state } = await protect(() => call('arb.reifyExtract', args))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
  for (const args of [
    ['project', slot, '/app/' + slot, '/app', '/other'],
    ['project', slot, '/other/' + slot, '/app', '/app'],
    ['project', slot, 'app/' + slot, 'app', 'app'],
    ['project', slot, '//' + slot, '/', '/'],
    ...['tmp', 'content-v2', 'index-v5', '..', '.git'].map(part =>
      ['project', part + '/' + slot, '/app/' + part + '/' + slot, '/app', '/app']),
  ]) {
    const { state } = await protect(() => call('arb.reifyExtract', args))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFEPATH')
  }
  for (const args of [['target', 'pkg', '/pkg', '/cache'], ['target', slot, '/tmp', '/tmp/cache'],
    ['target', slot, '/dir/slot', '/dir'], ['children', ['.git']], ['children', ['a/b']],
    ...[slot, 'node_modules/other', slot + '/node_modules/.bin', slot + '/lib/a',
      slot + '/node_modules/pkg/extra', 'node_modules/.bin/other/tool',
      slot + '/.git'].map(entry => ['clean', slot, [slot + '/file', entry]])]) {
    const { state } = await protect(() => call('arb.reifyExtract', args))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFEPATH')
  }
}

run('arb-reify-extract', 'reify-extract', extract, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
