'use strict'

const { constants } = require('node:fs')
const { open, lstat } = require('node:fs/promises')
const { resolve, join } = require('node:path')
const { call, problem } = require('./bridge.cjs')
const { publish, read } = require('./document.cjs')

const metadata = { bigint: true }
const unsafe = () => problem('EUNSAFECACHE', 'Invalid npx cache directory')
const changed = () => problem('ESTALE', 'File changed since it was read')
const same = (a, b) => a.dev === b.dev && a.ino === b.ino
const active = async (path, dir) => {
  if (!same(await lstat(path, metadata), dir)) {
    throw changed()
  }
}

const snapshot = async file => {
  const handle = await open(file, constants.O_NOFOLLOW | constants.O_RDONLY | constants.O_NONBLOCK)
  try {
    const info = await handle.stat(metadata)
    if (!info.isFile() || info.nlink !== 1n) {
      throw unsafe()
    }
    const data = await handle.readFile('utf8')
    if ((await handle.stat(metadata)).ctimeNs !== info.ctimeNs) {
      throw changed()
    }
    return { info, data }
  } finally {
    await handle.close()
  }
}

// Keep the sorted hash input distinct from the original _npx.packages.
// A lease cannot be reused to rewrite the manifest in another directory.
const prepare = async (root, packages) => {
  const key = [resolve(root), [...packages], [...packages].sort((a, b) => a.localeCompare(b, 'en'))]
  const path = await call('exec.prepare', key)
  const dir = await lstat(path, metadata)
  if (!dir.isDirectory()) {
    throw unsafe()
  }
  const check = async () => {
    if (await call('exec.prepare', key) !== path) {
      throw changed()
    }
    await active(path, dir)
  }
  const save = async owned => {
    await check()
    const file = join(path, 'package.json')
    let source
    try {
      source = await snapshot(file)
    } catch (err) {
      if (err.code !== 'ESTALE' && err.code !== 'EUNSAFECACHE') {
        err.message = 'Could not read package.json: ' + err
      }
      throw err
    }
    let data
    try {
      data = await call('exec.record', [key, source.data])
    } catch (err) {
      if (err.code === 'EJSONPARSE') {
        // Reconstruct the JavaScript JSONParseError with its systemError.
        try {
          await read(file)
        } catch (parse) {
          parse.message = 'Invalid package.json: ' + parse
          throw parse
        }
      }
      throw err
    }
    await active(path, dir)
    if (data !== null) {
      await owned?.()
      await publish(file, source.info, false, data)
    }
  }
  return { key, path, lock: join(path, 'concurrency.lock'), bin: join(path, 'node_modules/.bin'), check, save }
}

module.exports = prepare
