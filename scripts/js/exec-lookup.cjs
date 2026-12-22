'use strict'

const assert = require('node:assert/strict')
const { mkdirSync, writeFileSync, symlinkSync } = require('node:fs')
const { join, resolve, relative } = require('node:path')
const { pathToFileURL } = require('node:url')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const manifest = 'exec/lib/get-bin-from-manifest.js'
const files = 'exec/lib/file-exists.js'
const getter = require('../../workspaces/libnpmexec/lib/get-bin-from-manifest.js')
const promises = require('node:fs/promises')
const stat = promises.stat
let observed
promises.stat = async path => {
  observed.push(String(path))
  return stat(path)
}
const exists = require('../../workspaces/libnpmexec/lib/file-exists.js')
const run = (op, ...args) => (lib, opts, effects) => {
  observed = effects
  return lib[op](...args)
}
const ok = (r, value) => assert.deepStrictEqual(r.state.result, [typeof value, value])
const failed = (r, name = 'Error') => assert.equal(r.state.error.name, name)

const tests = async (compare, protect, origin, contrast) => {
  const obj = {}
  const sym = Symbol('x')
  const same = () => {}
  const names = ['p', '@s/p', 'q', '@s/q', 'unknown', '@/p', '@a/b/p', '@s/', '0', '2', '']
  const maps = [null, {}, { p: 'p' }, { q: 'x', p: 'x' }, { p: './p', q: 'q' }, { q: 0, p: false },
    { q: true, p: 0 }, { q: {}, p: {} }, { q: obj, p: obj }, { q: 0, p: -0 }, { q: NaN, p: NaN },
    { q: 'x', p: '' }, { q: 'x', p: undefined }, { p: null, q: null }, { q: null, p: undefined },
    { q: 1n, p: 1n }, { q: 1, p: 1n }, { q: Symbol('x'), p: sym }, { q: sym, p: sym },
    { p: same, q: () => {} }, { q: same, p: same }, { 2: 'two', 0: 'zero', p: 'p' }, [{}, null, 1],
    { 'b/p': 'nested', '@/p': 'raw', '': 'empty' }, { '': false }, 'cli', 'aaa', [], 1, Object.create(null)]
  for (const bin of maps) {
    for (const name of names) {
      const pkg = { name, bin, _id: name + '@1.2.3' }
      const result = await compare(manifest, fn => fn(pkg))
      if (result.state.error) {
        failed(result)
        assert.equal(result.state.error.properties[1][0][3][1], pkg._id)
      } else {
        assert(Object.keys(bin).includes(result.state.result[1]))
      }
    }
  }
  for (const name of [null, undefined, 1, {}, []]) {
    failed(await compare(manifest, fn => fn({ name, bin: { p: 'x', q: 'y' } })), 'TypeError')
    ok(await compare(manifest, fn => fn({ name, bin: { p: 'x' } })), 'p')
  }
  for (const name of ['constructor', 'toString', '__proto__', 'valueOf', 'hasOwnProperty']) {
    for (const pkg of [name, '@s/' + name]) {
      const { original, native } = await contrast(manifest, fn => fn({ name: pkg, bin: { p: 'x', q: 'y' } }), [])
      ok(original, name)
      failed(native)
      ok(await compare(manifest, fn => fn({ name: pkg, bin: { p: 'x', [name]: 'y' } })), name)
    }
  }
  for (const arg of [null, undefined]) {
    failed(await compare(manifest, fn => fn(arg)), 'TypeError')
  }
  const lazy = await compare(manifest, (fn, opts, log) => fn({
    get name () { throw new Error('unused') },
    get bin () { log.push('bin'); return { first: obj, second: obj } },
  }))
  ok(lazy, 'first')
  assert.deepEqual(lazy.effects, ['bin'])

  const root = resolve('project/Équipe')
  const sub = join(root, 'Sub Space')
  const leaf = join(sub, 'x/y')
  const bin = directory => join(directory, 'node_modules/.bin')
  const points = [leaf, join(sub, 'x'), sub, root]
  for (const [index, dir] of points.entries()) {
    mkdirSync(bin(dir), { recursive: true })
    writeFileSync(join(bin(dir), 'cmd' + index), 'data only', { mode: 0o600 })
    writeFileSync(join(bin(dir), 'common'), '')
  }
  mkdirSync(join(bin(leaf), 'folder'))
  symlinkSync('common', join(bin(leaf), 'link'))
  symlinkSync('absent', join(bin(leaf), 'broken'))
  symlinkSync('cycle', join(bin(leaf), 'cycle'))
  const paths = ['common', 'link', 'folder', 'broken', 'cycle', 'absent'].map(name => join(bin(leaf), name))
  for (const path of paths) {
    for (const value of [path, pathToFileURL(path), Buffer.from(path)]) {
      const r = await compare(files, run('fileExists', value))
      ok(r, paths.slice(0, 2).includes(path))
      assert.deepEqual(r.effects, [String(value)])
    }
  }
  for (const bad of [null, undefined, {}, 'a\0b', 0, true]) {
    ok(await compare(files, run('fileExists', bad)), false)
  }
  for (const start of [leaf, relative('.', leaf), leaf + '/../y/', leaf + '//.']) {
    for (const boundary of points) {
      for (const limit of [boundary, boundary.toUpperCase(), relative('.', boundary)]) {
        for (const [index, dir] of points.entries()) {
          const r = await compare(files, run('localFileExists', start, 'cmd' + index, limit))
          ok(r, index <= points.indexOf(boundary) ? bin(dir) : false)
          const visited = points.slice(0, Math.min(index, points.indexOf(boundary)) + 1)
          assert.deepStrictEqual(r.effects, visited.map(path => join(bin(path), 'cmd' + index)))
        }
      }
    }
    for (const cmd of ['link', 'broken', 'folder', 'common', 'cycle', './common',
      '../.bin/common', join(bin(root), 'cmd3'), 'bad\0name']) {
      await compare(files, run('localFileExists', start, cmd, root))
    }
  }
  ok(await compare(files, run('localFileExists', sub, 'cmd3', 'not-an-ancestor')), bin(root))
  ok(await compare(files, run('localFileExists', sub, 'vnpm-synthetic-missing-1743', 'unrelated')), false)
  for (const invalid of [null, undefined, 1, {}, []]) {
    for (const args of [[invalid, 'x', root], [leaf, invalid, root], [leaf, 'absent', invalid]]) {
      failed(await compare(files, run('localFileExists', ...args)), 'TypeError')
    }
    ok(await compare(files, run('localFileExists', leaf, 'common', invalid)), bin(leaf))
  }
  for (const [op, rows] of [['bin', [[], [[], 1], [[true], null], [[[1, '2', true]], 'p']]],
    ['paths', [[], ['/', 'cmd', '/x', null], ['a', 'b', '/a', null], ['/', 'a', '/', 'b'], ['/', 'b', '/', 2]]]]) {
    for (const input of rows) {
      const r = await protect(files, () => call('exec.' + op, input))
      assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
    }
  }
}

runCases('exec-lookup.jsonl', { [manifest]: getter, [files]: exists }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
  .finally(() => { promises.stat = stat })
