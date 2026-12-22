'use strict'

const { resolve } = require('node:path')
const {
  constants: fs, existsSync, closeSync, openSync, readSync, fstatSync,
} = require('node:fs')
const { callSync, problem } = require('./bridge.cjs')

const directory = fs.O_DIRECTORY | fs.O_NOFOLLOW | fs.O_RDONLY
const unsafe = () => problem('EUNSAFEFILE', 'Unsafe extension file')
const stale = () => problem('ESTALE', 'Extension file changed during discovery')
const capacity = 64 * 1024 * 1024

// The Linux development adapter opens each component through a directory
// descriptor. A symlink in a parent must not reopen a path outside root.
const read = path => {
  const parts = path.slice(1).split('/')
  const file = parts.pop()
  let fd = openSync('/', directory)
  try {
    for (const entry of parts) {
      const child = openSync('/proc/self/fd/' + fd + '/' + entry, directory)
      const previous = fd
      fd = child
      closeSync(previous)
    }
    const source = openSync('/proc/self/fd/' + fd + '/' + file, fs.O_RDONLY | fs.O_NOFOLLOW | fs.O_NONBLOCK)
    const previous = fd
    fd = source
    closeSync(previous)
    const first = fstatSync(fd, { bigint: true })
    if (first.isDirectory()) {
      // Match the host's EISDIR for a path ending with a project directory.
      readSync(fd, Buffer.alloc(1), 0, 1, 0)
    }
    if (!first.isFile() || first.size > capacity || first.nlink !== 1n) {
      throw unsafe()
    }
    const bytes = Buffer.alloc(Number(first.size))
    for (let i = 0; i < bytes.length;) {
      const count = readSync(fd, bytes, i, bytes.length - i, i)
      if (!count) {
        throw stale()
      }
      i += count
    }
    if (first.ctimeNs !== fstatSync(fd, { bigint: true }).ctimeNs) {
      throw stale()
    }
    return bytes
  } catch (err) {
    if (err.code === 'ENOENT') {
      return null
    }
    if (err.code === 'ELOOP' || err.code === 'ENOTDIR') {
      throw unsafe()
    }
    throw err
  } finally {
    closeSync(fd)
  }
}

const discover = (root, extensionFile) => {
  if (extensionFile) {
    // Validate argument types with the host's path implementation.
    resolve(root, extensionFile)
  }
  const args = [root, resolve(root), extensionFile || '']
  const paths = callSync('arb.discovery', [...args, null])
  const files = paths.map(read)
  const selection = callSync('arb.discovery', [...args, files.map(f => f !== null)])
  if (selection === null) {
    return null
  }
  const [path, format] = selection
  return { path, format, bytes: files[paths.indexOf(path)] }
}

const hasExtensionFile = dir =>
  callSync('arb.discovery', [dir, resolve(dir), '', null]).some(existsSync)

module.exports = { discover, hasExtensionFile, read }
