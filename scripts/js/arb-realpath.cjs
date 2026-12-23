'use strict'

// Exercise the cache used by lib/arborist/load-actual.js and build-ideal-tree.js
// on a private graph of ordinary files, directories and symlinks.
const assert = require('node:assert/strict')
const { mkdirSync, symlinkSync, writeFileSync, lstatSync } = require('node:fs')
const { resolve, dirname } = require('node:path')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const realpath = require('../../workspaces/arborist/lib/realpath.js')
const root = resolve('project')
const folder = resolve(root, 'dir')
const alias = resolve(root, 'alias')
const file = resolve(folder, '文件.txt')
mkdirSync(folder, { recursive: true })
writeFileSync(file, 'ok')
for (const [name, target] of [['alias', 'dir'], ['二', 'alias'], ['dir/link', '../alias/文件.txt'],
  ['to-file', file], ['broken', './absent'], ['self', './self'], ['one', 'two'], ['two', 'one']]) {
  symlinkSync(target, resolve(root, name))
}

const operation = (path, mask, depth, repeat) => async (read, effects) => {
  const ids = new Map()
  const shape = item => {
    if (!item || typeof item !== 'object') {
      return item
    }
    if (!ids.has(item)) {
      ids.set(item, ids.size)
    }
    return [ids.get(item), item instanceof Promise ? 'pending' : item.mode]
  }
  const cache = label => new class extends Map {
    get (key) { effects.push([label, 'get', key]); return super.get(key) }
    has (key) { effects.push([label, 'has', key]); return super.has(key) }
    set (key, value) { effects.push([label, 'set', key, shape(value)]); return super.set(key, value) }
  }()
  const paths = cache('p')
  const stats = cache('s')
  if (mask & 1) {
    paths.set(root, root)
  }
  if (mask & 2) {
    paths.set(folder, folder)
    paths.set(alias, folder)
  }
  if (mask & 4) {
    stats.set(file, lstatSync(file))
    stats.set(alias, lstatSync(alias))
  }
  if (mask & 8) {
    paths.set(resolve(path), '<cached>')
  }
  if (mask & 16) {
    paths.set(dirname(resolve(path)), undefined)
  }
  if (mask & 32) {
    const pending = Promise.resolve(lstatSync(folder))
    stats.set(resolve(path), pending)
  }
  const observe = () => effects.push([[...paths], [...stats].map(([k, v]) => [k, shape(v)])])
  const one = async () => {
    try {
      const result = read(path, paths, stats, depth)
      assert(result instanceof Promise)
      observe()
      return await result
    } catch (e) {
      if (e instanceof assert.AssertionError) {
        throw e
      }
      return [e.name, e.message, Object.entries(e)]
    } finally {
      observe()
    }
  }
  const result = []
  if (repeat) {
    result.push(await one())
  }
  result.push(await one())
  return result
}

const tests = async (compare, protect) => {
  await compare(read => [read.name, read.length])
  for (const suffix of ['', 'dir', 'dir/文件.txt', 'alias/文件.txt', 'alias', '二/文件.txt',
    'dir/link', 'to-file', 'absent', 'broken', 'missing/file', 'self', 'to-file/child']) {
    const path = resolve(root, suffix)
    for (const mask of [0, 1, 3, 4, 5, 7, 8, 9, 16, 17, 24, 32, 33, 35, 40]) {
      for (const depth of [undefined, 0, 1996, 1999, 2000, 2001]) {
        await compare(operation(path, mask, depth, true))
      }
    }
  }
  for (const name of ['project/dir/../alias', './project/二/文件.txt', '/', '.', '', 'project/one']) {
    for (const mask of [0, 1, 7, 8, 9]) {
      for (const depth of [1990, 1998, 1999, 2000, 2001]) {
        await compare(operation(name, mask, depth, false))
      }
    }
  }
  for (const name of [undefined, null, {}, 1]) {
    await compare(read => read(name, new Map(), new Map()))
    await compare(read => read(name, new Map(), new Map(), 2001))
  }
  for (const name of ['dir', 'alias', 'dir/文件.txt', 'absent']) {
    await compare(async (read, effects) => {
      const path = resolve(root, name)
      const paths = new Map([[root, root], [folder, folder]])
      const stats = new Map()
      const first = read(path, paths, stats)
      const item = stats.get(path)
      const second = read(path, paths, stats)
      effects.push([item instanceof Promise, item === stats.get(path)])
      const [a, b] = await Promise.allSettled([first, second])
      return [a, b, a.reason === b.reason, [...paths], [...stats.keys()]]
    })
  }
  for (const args of [1, {}, [], ['loop'], ['loop', 123], ['loop', 'a', 'b']]) {
    const { state } = await protect(() => call('arb.realpath', args))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-realpath', 'realpath', realpath, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
