'use strict'

const { basename, dirname, resolve } = require('node:path')
const { constants: fs, lstatSync, openSync, readSync, closeSync, fstatSync, ftruncateSync,
  fchmodSync, writeFileSync, unlinkSync } = require('node:fs')
const { open, mkdir } = require('node:fs/promises')
const { ini } = require('./config-io.cjs')
const { before, requireLayer, loadError } = require('./config-store.cjs')
const { callSync, problem } = require('./bridge.cjs')

const versions = new WeakMap()
const big = { bigint: true }
const observe = path => lstatSync(path, { ...big, throwIfNoEntry: false })
const kind = stat => stat ? stat.isFile() && stat.nlink === 1n : null
const stable = (a, b) => !!a && !!b && a.dev === b.dev && a.ino === b.ino && a.ctimeNs === b.ctimeNs
const stale = () => problem('ESTALE', 'Config changed since it was loaded')

const remember = (layer, file, text, error) => {
  if (typeof file !== 'string' || !file || (error && error.code !== 'ENOENT')) {
    return
  }
  const path = resolve(file)
  const info = error ? undefined : observe(path)
  if (error || info) {
    versions.set(layer, { path, info, bytes: error ? null : Buffer.from(text) })
  }
}

const directoryFlags = fs.O_DIRECTORY | fs.O_NOFOLLOW | fs.O_RDONLY
const parent = async (dir, create) => {
  let handle = await open('/', directoryFlags)
  try {
    for (const name of dir.split('/').filter(Boolean)) {
      const child = '/proc/self/fd/' + handle.fd + '/' + name
      let next
      try {
        next = await open(child, directoryFlags)
      } catch (err) {
        if (err.code !== 'ENOENT') {
          throw err
        }
        if (!create) {
          await handle.close()
          return null
        }
        await mkdir(child, { mode: 0o700 })
        next = await open(child, directoryFlags)
      }
      const previous = handle
      handle = next
      await previous.close()
    }
    return handle
  } catch (error) {
    await handle.close()
    throw error
  }
}

// Read the exact loaded bytes without changing the write offset.
const matches = (fd, bytes) => {
  const buffer = Buffer.alloc(bytes.length)
  let offset = 0
  while (offset < buffer.length) {
    const n = readSync(fd, buffer, offset, buffer.length - offset, offset)
    if (!n) {
      return false
    }
    offset += n
  }
  return bytes.equals(buffer)
}

const save = async (config, where) => {
  before(config, 'save')
  const { mode } = requireLayer(where, true)
  const layer = config.data.get(where)
  layer[loadError] = null
  const old = versions.get(layer)
  const text = ini.stringify(layer.raw).trim()
  const empty = !text
  const initial = old && old.path === resolve(layer.source) ? kind(old.info) : false
  const decide = (current, same) => callSync('config.save', [initial, current, same, empty])
  if (initial === false) {
    return decide(null, false)
  }
  if (process.platform !== 'linux') {
    throw problem('ENOTSUP', 'Saving config requires Linux descriptor-relative paths')
  }
  const dir = await parent(dirname(old.path), !empty && initial === null)
  let fd
  try {
    const path = dir && '/proc/self/fd/' + dir.fd + '/' + basename(old.path)
    const info = path && observe(path)
    let same = false
    if (info && kind(info) && stable(old.info, info) && info.size === BigInt(old.bytes.length)) {
      fd = openSync(path, (empty ? fs.O_RDONLY : fs.O_RDWR) | fs.O_NOFOLLOW | fs.O_NONBLOCK)
      same = stable(info, fstatSync(fd, big)) && matches(fd, old.bytes)
    }
    const action = decide(kind(info), same)
    if (action === 'skip') {
      return
    }
    if (!dir || !stable(await dir.stat(big), observe(dirname(old.path)))) {
      throw stale()
    }
    if (action === 'create') {
      fd = openSync(path, fs.O_CREAT | fs.O_EXCL | fs.O_NOFOLLOW | fs.O_WRONLY, 0o600)
    }
    const target = fstatSync(fd, big)
    if (!kind(target) || !stable(target, observe(path)) || (info && !stable(info, target))) {
      throw stale()
    }
    if (action === 'delete') {
      unlinkSync(path)
      versions.set(layer, { path: old.path })
      return
    }
    const bytes = Buffer.from(text + '\n')
    fchmodSync(fd, 0o600)
    ftruncateSync(fd)
    writeFileSync(fd, bytes)
    fchmodSync(fd, mode)
    const saved = fstatSync(fd, big)
    if (!stable(saved, observe(path)) || !kind(saved)) {
      throw stale()
    }
    versions.set(layer, { path: old.path, info: saved, bytes })
  } finally {
    try {
      if (fd !== undefined) {
        closeSync(fd)
      }
    } finally {
      await dir?.close()
    }
  }
}

module.exports = { remember, save }
