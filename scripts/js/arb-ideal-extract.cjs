'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const fs = require('node:fs')
const { dirname, join, resolve, basename } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { write, files } = require('./arb-tree.cjs')
const { sri } = require('./archive-http.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { send } = require('../../workspaces/binary.cjs')
const native = require('../../workspaces/arb-ideal-extract.cjs')
const ref = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))
const original = { extract: ref('pacote').extract, withTmp: ref('cacache').tmp.withTmp }
const tar = old('tar')
const cache = resolve('temp-cache')
const temp = join(cache, 'tmp')
const root = resolve('input')
const pkg = {
  name: 'pkg', version: '1.0.0', bin: { tool: './bin/tool' },
  dependencies: { demo: '1' }, bundleDependencies: ['demo'],
  scripts: { prepare: 'echo unexpected > ran' },
}
const bundled = { name: 'demo', version: '1.0.0', dependencies: { next: '2' } }
write(join(root, 'package'), {
  'package.json': JSON.stringify(pkg), 'lib.js': 'module.exports = 2', bin: { tool: 'tool' },
  node_modules: { demo: { 'package.json': JSON.stringify(bundled), file: 'bundled content' } },
  '.gitignore': 'out', lib: { '.npmignore': 'other', '.gitignore': 'secondary' },
  alias: ['lib.js'],
})
fs.writeFileSync(join(root, 'package/binary'), Buffer.of(0, 1, 2, 0xfe, 0xff))
fs.chmodSync(join(root, 'package/bin/tool'), 0o600)
fs.chmodSync(join(root, 'package/lib.js'), 0o750)
const create = gzip => {
  const file = join(root, gzip ? 'p.tgz' : 'p.tar')
  tar.c({ cwd: root, file, gzip, portable: true, sync: true }, ['package'])
  return file
}
const snapshot = dir => files(dir).map(([path, mode, links, , , value]) =>
  [path.slice(dir.length), mode, links, value])
const trial = (file, settings, fail = false) => async (api, effects) => {
  fs.rmSync(cache, { recursive: true, force: true })
  const before = files(root)
  const uri = 'file:' + file
  const opts = { offline: true, ignoreScripts: true, preferOnline: true, resolved: uri, ...settings }
  let invoked = 0
  try {
    return await api.withTmp(cache, opts, async dir => {
      const prefix = opts.tmpPrefix || ''
      // The six random characters have no shared value. Record them first,
      // then compare the exact parent, prefix and all extracted entries.
      fs.appendFileSync('arb-ideal-extract-dirs.jsonl', JSON.stringify({ original: api === original, dir }) + '\n')
      assert.equal(dirname(dir), temp)
      assert.equal(basename(dir).slice(0, -6), prefix)
      assert.match(basename(dir).slice(-6), /^[A-Za-z0-9]{6}$/)
      effects.push([++invoked, dirname(dir), prefix, snapshot(dir)])
      try {
        const result = await api.extract(uri, dir, opts)
        if (fail) {
          throw new Error('fixture inspection stopped')
        }
        return result
      } finally {
        effects.push(snapshot(dir))
      }
    })
  } finally {
    assert.equal(invoked, 1)
    assert.deepEqual(files(root), before)
    assert.deepEqual(fs.readdirSync(temp), [])
    effects.push(snapshot(cache))
  }
}

const tests = async (compare, protect) => {
  for (const file of [create(true), create(false)]) {
    const bytes = fs.readFileSync(file)
    for (const tmpPrefix of ['', 'bundle-']) {
      for (const allowGitIgnore of [false, true]) {
        for (const umask of [0, 0o027, 0o077]) {
          for (const fmode of [undefined, 0o600, 0o755]) {
            const out = await compare(trial(file, { tmpPrefix, allowGitIgnore, umask, fmode }))
            assert.ok(out.state.value)
          }
        }
      }
    }
    for (const alg of ['sha512', 'sha1']) {
      const out = await compare(trial(file, { integrity: sri(alg, bytes) }))
      assert.ok(out.state.value)
    }
    for (const extra of [{ allowFile: 'none' }, { allowFile: 'root' }]) {
      const out = await compare(trial(file, extra))
      assert.ok(out.state.error)
    }
    const out = await compare(trial(file, {}, true))
    assert.equal(out.state.error.message, 'fixture inspection stopped')
  }
  const discovered = join(root, 'discovered.tgz')
  write(join(root, 'discovery'), {
    'package.json': JSON.stringify({ name: 'discovery', version: '1.0.0', directories: { bin: 'bin' } }),
    bin: { one: '1', two: '2' }, other: '3',
  })
  tar.c({ cwd: root, file: discovered, gzip: true, portable: true, sync: true }, ['discovery'])
  assert.ok((await compare(trial(discovered, {}))).state.value)
  const file = join(root, 'p.tgz')
  const bytes = fs.readFileSync(file)
  const uri = 'file:' + file
  for (const fields of [null, [], ['/', ''], [cache, '.'], [cache, 'a/b'], [cache, 2]]) {
    const out = await protect(() => call('arb.idealExtract', fields))
    assert.ok(out.state.error)
  }
  const rejected = await protect(() => native.extract(uri, root, {}))
  assert.ok(rejected.state.error)
  await native.withTmp(cache, {}, async dir => {
    const input = [cache, '', sri('sha512', bytes), '0', '438', false, true]
    for (const [index, wrong, code] of [
      [0, root, 'EPACKUNSAFE'], [1, 'other', 'EPACKUNSAFE'],
      [2, sri('sha512', 'not package'), 'EINTEGRITY'], [3, '512', 'EAPIPROTOCOL'],
      [4, '-1', 'EAPIPROTOCOL'], [5, 1, 'EAPIPROTOCOL'],
    ]) {
      const args = input.with(index, wrong)
      const out = await protect(() => send('arb.idealExtract', args, bytes, dir))
      assert.equal(out.state.error.properties[1][0][3][1], code)
      assert.deepEqual(fs.readdirSync(dir), [])
    }
    const result = await protect(() => native.extract(uri, dir, { offline: true }))
    assert.ok(result.state.value)
    const before = files(dir)
    const retry = await protect(() => native.extract(uri, dir, {}))
    assert.ok(retry.state.error)
    const occupied = await protect(() => send('arb.idealExtract', input, bytes, dir))
    assert.ok(occupied.state.error)
    assert.deepEqual(files(dir), before)
  })
  assert.deepEqual(fs.readdirSync(temp), [])
}

run('arb-ideal-extract', 'ideal-extract', native, tests, original)
