'use strict'

const { constants: flags } = require('node:fs')
const { open, lstat } = require('node:fs/promises')
const { dirname, isAbsolute } = require('node:path')
const { capacity } = require('./binary.cjs')
const { problem } = require('./bridge.cjs')
const source = require('./pack-source.cjs')
const store = require('./pack-store.cjs')
const download = require('./pack-download.cjs')

const changed = () => problem('ESTALE', 'Package archive changed during read')
const unsafe = () => problem('EUNSAFEFILE', 'Expected a regular package archive without symbolic links')

// As for cache writes, directory ancestors are assumed stable during
// the operation. Check the hierarchy and never follow the final link.
const parents = async path => {
  if (!isAbsolute(path)) {
    throw unsafe()
  }
  const lineage = []
  for (let parent = dirname(path); parent !== '/'; parent = dirname(parent)) {
    lineage.push(parent)
  }
  for (const parent of lineage.reverse()) {
    try {
      if ((await lstat(parent)).isSymbolicLink()) {
        throw unsafe()
      }
    } catch (error) {
      if (error.code === 'ENOENT' || error.code === 'ENOTDIR') {
        break // Let open report the original full path and syscall.
      }
      throw error
    }
  }
}

const read = async path => {
  await parents(path)
  const handle = await open(path, flags.O_RDONLY | flags.O_NONBLOCK | flags.O_NOFOLLOW)
  try {
    const before = await handle.stat({ bigint: true })
    if (before.isDirectory()) {
      return await handle.readFile() // Linux EISDIR from read(2).
    }
    if (!before.isFile()) {
      throw unsafe()
    }
    if (before.size > capacity) {
      throw problem('EAPISIZE', 'Package archive exceeds size limit')
    }
    const bytes = Buffer.allocUnsafe(Number(before.size))
    for (let pos = 0; pos < bytes.length;) {
      const { bytesRead } = await handle.read(bytes, pos, bytes.length - pos, pos)
      if (!bytesRead) {
        throw changed()
      }
      pos += bytesRead
    }
    const after = await handle.stat({ bigint: true })
    if (after.ctimeNs !== before.ctimeNs || after.size !== before.size) {
      throw changed()
    }
    return bytes
  } finally {
    await handle.close()
  }
}

const transfer = async (entry, opts, integrity) => {
  const bytes = await read(entry.fetch)
  const tarball = await source.verified(bytes, entry.fetch, entry.from, integrity, opts)
  if (opts.cache) {
    await store.record(tarball, opts.cache, integrity, opts)
  }
  return tarball
}

const fetch = (entry, opts) => download.load(entry, opts, opts.integrity, transfer)

const build = async (entry, opts) =>
  download.finish(entry, opts, await download.manifest(entry, opts, fetch), fetch)

module.exports = { build, transfer, fetch }
