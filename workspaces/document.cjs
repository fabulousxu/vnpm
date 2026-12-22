'use strict'

const { constants: fs, fstatSync, lstatSync, ftruncateSync, writeFileSync } = require('node:fs')
const { readFile, lstat, open } = require('node:fs/promises')
const { resolve } = require('node:path')
const { call } = require('./bridge.cjs')

const newline = Symbol.for('newline')
const indent = Symbol.for('indent')
const versions = new WeakMap()
const metadata = { bigint: true }
const readFlags = fs.O_RDONLY | fs.O_NOFOLLOW | fs.O_NONBLOCK
const changed = () => Object.assign(new Error('File changed since it was read'), { code: 'ESTALE' })

class JSONParseError extends SyntaxError {
  constructor (systemError, [position, message]) {
    super(message)
    Object.assign(this, { position, code: 'EJSONPARSE', systemError })
  }
  get name () { return this.constructor.name }
  set name (value) {}
  get [Symbol.toStringTag] () { return this.constructor.name }
}

const sameFile = (a, b) => a.ino === b.ino && a.dev === b.dev
const stable = (a, b) => sameFile(a, b) && a.ctimeNs === b.ctimeNs

// Retain object identity and the exact original bytes independently of
// modifications made by the caller, JSON revivers or lifecycle scripts.
const read = async file => {
  const handle = await open(file, readFlags)
  let bytes, info
  try {
    info = await handle.stat(metadata)
    if (!info.isFile() && !info.isDirectory()) {
      throw Object.assign(new Error('Expected a regular file'), { code: 'EUNSAFEFILE' })
    }
    bytes = await handle.readFile()
    if (!stable(info, await handle.stat(metadata))) {
      throw changed()
    }
  } finally {
    await handle.close()
  }
  const raw = bytes.toString()
  let pkg
  try {
    pkg = JSON.parse(raw.replace(/^\uFEFF/, ''))
  } catch (error) {
    throw new JSONParseError(error, await call('document.read', [raw, false]))
  }
  if (pkg && typeof pkg === 'object') {
    const style = await call('document.read', [raw, true])
    pkg[newline] = style[0]
    pkg[indent] = style[1]
    versions.set(pkg, { file: resolve(file), info, bytes })
  }
  return pkg
}

const observe = async file => {
  try {
    return await lstat(file, metadata)
  } catch (error) {
    if (error.code === 'ENOENT') {
      return null
    }
    throw error
  }
}

// An existing regular file keeps its inode and access mode. An absent
// destination must still be absent at exclusive open. Check the actual
// descriptor and the directory entry again before any truncation.
const publish = async (file, info, create, data) => {
  const mode = fs.O_WRONLY | fs.O_NOFOLLOW | fs.O_NONBLOCK |
    (create ? fs.O_CREAT | fs.O_EXCL : 0)
  const handle = await open(file, mode)
  try {
    const opened = fstatSync(handle.fd, metadata)
    if ((!create && !stable(info, opened)) || opened.nlink !== 1n ||
        !stable(opened, lstatSync(file, metadata))) {
      throw changed()
    }
    ftruncateSync(handle.fd)
    writeFileSync(handle.fd, data)
    return opened
  } finally {
    await handle.close()
  }
}

const write = async (file, pkg) => {
  const { [indent]: spacing = 2, [newline]: eol = '\n' } = pkg
  delete pkg._id
  const encoded = String(JSON.stringify(pkg, null, spacing))
  const old = versions.get(pkg)
  const expected = old?.file === resolve(file)
  const info = await observe(file)
  const kind = info && [info.isFile(), info.nlink === 1n]
  const same = !!(expected && info && sameFile(old.info, info))
  const matches = same && kind[0] && kind[1] && old.bytes.equals(await readFile(file, { flag: readFlags }))
  const [create, data] = await call('document.write', [kind, expected, same, matches, String(eol), encoded])
  const saved = await publish(file, info, create, data)
  if (pkg && typeof pkg === 'object') {
    versions.set(pkg, { file: resolve(file), info: saved, bytes: Buffer.from(data) })
  }
}

module.exports = { read, write, publish }
