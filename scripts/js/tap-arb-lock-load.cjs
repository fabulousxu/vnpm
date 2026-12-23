'use strict'

const t = require('tap')
const { mkdirSync, writeFileSync, rmSync } = require('node:fs')
const { resolve } = require('node:path')
const Shrink = require('../vnpm-adapter/workspaces/arborist/lib/shrinkwrap.js')

t.test('loading, repeated use, missing files, format and constructor options', async t => {
  const path = t.testdir()
  const lock = resolve(path, 'package-lock.json')
  const sw = new Shrink()
  t.equal(Shrink.defaultLockfileVersion, 3)
  t.equal(Shrink.keyOrder[0], 'name')
  t.equal(sw.lockfileVersion, null)
  t.throws(() => sw.add({}), /run load/)
  t.equal((await Shrink.reset({ path })).loadedFromDisk, false)
  const s = await Shrink.load({ path })
  t.equal(s.loadedFromDisk, false)
  writeFileSync(resolve(path, 'yarn.lock'), 'x@^1:\n  version "1.2.3"\ninvalid\n')
  writeFileSync(lock, '{')
  t.equal(await s.load(), s)
  t.equal(s.yarnLock.entries.get('x@^1').version, '1.2.3')
  t.equal(s.checkYarnLock('x@^1').raw, 'x@^1')
  t.equal(s.loadingError.code, 'EJSONPARSE')
  t.equal((await Shrink.reset({ path })).loadedFromDisk, true)
  writeFileSync(lock, '{"lockfileVersion":5}')
  await t.rejects(s.load(), { code: 'ELOCKFILEVERSION' })
  writeFileSync(lock, '{"dependencies":{"x":{"version":"1.2.3"}}}')
  writeFileSync(resolve(path, 'package.json'), '{"name":"r","version":"1.0.0"}')
  const old = await Shrink.load({ path })
  t.equal(old.ancientLockfile, true)
  t.equal(old.get('').version, '1.0.0')
  t.equal(old.get('node_modules/x').version, '1.2.3')
  writeFileSync(lock, '{"lockfileVersion":1,"requires":true}')
  t.equal((await Shrink.load({ path })).lockfileVersion, 3)
  writeFileSync(lock, '{"lockfileVersion":2,"packages":{"":{"packageExtensionsHash":"p","npmExtensionHash":"n"}}}')
  const modern = await Shrink.load({ path })
  t.equal(modern.lockfileVersion, 2)
  t.equal(modern.npmExtensionHash, 'n')
  t.equal(modern.packageExtensionsHash, 'p')
  const fresh = await Shrink.load({ path, lockfileVersion: '4x', indent: 3, newline: '\n' })
  t.equal(fresh.data.lockfileVersion, 4)
  fresh.inferFormattingOptions({})
  t.equal(fresh.indent, '')
  rmSync(lock)
  mkdirSync(lock)
  t.equal((await Shrink.load({ path })).loadingError.code, 'EISDIR')
  mkdirSync(resolve(path, 'node_modules'))
  writeFileSync(resolve(path, 'node_modules/.package-lock.json'), '{"packages":{}}')
  t.ok((await Shrink.load({ path, hiddenLockfile: true })).loadedFromDisk)
  class Broken extends Shrink {
    get loadFiles () {
      return Promise.reject(Object.assign(new Error('transport'), { code: 'EAPIPROCESS' }))
    }
  }
  await t.rejects(new Broken().load(), { code: 'EAPIPROCESS' })
})

t.test('add only fills compatible fields, then updates on get', t => {
  const s = new Shrink()
  s.reset()
  const root = { path: s.path, package: {}, integrity: null, resolved: null }
  s.add(root)
  t.equal(s.tree, root)
  t.equal(root.integrity, null)
  t.equal(root.resolved, null)
  const loc = 'node_modules/x'
  const path = resolve(s.path, loc)
  for (const url of ['https://example.test/p.tgz', 'file:../p']) {
    s.data.packages[loc] = { version: '1.0.0', integrity: 'digest', resolved: url }
    const node = { path, package: { version: '1.0.0' }, version: '1.0.0', resolved: null, integrity: null }
    s.add(node)
    t.equal(node.integrity, 'digest')
    t.equal(node.resolved, url.startsWith('file:') ? 'file:' + resolve(s.path, '../p') : url)
    node.package.deprecated = 'yes'
    t.equal(s.get(path).deprecated, 'yes')
    node.integrity = null
    s.add(node)
    t.equal(node.integrity, 'digest')
    s.add(node)
    s.delete(path)
    t.strictSame(s.get(path), {})
  }
  const row = { resolved: 'file:./p', integrity: 'lock', version: '1.0.0' }
  for (const [resolved, integrity, version] of [[null, 'x', '2'], ['y', null, ''], [null, null, '2']]) {
    s.data.packages[loc] = row
    const node = { path, package: { _integrity: 'own' }, resolved, integrity, version }
    s.add(node)
    t.equal(node.integrity, integrity || 'own')
    t.equal(node.resolved, resolved)
    s.delete(path)
  }
  t.strictSame(Shrink.metaFromNode({ package: {} }, s.path), {})
  t.end()
})
