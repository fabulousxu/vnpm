'use strict'

const { constants, closeSync, openSync, lstatSync } = require('node:fs')
const { open, unlink, mkdir, access } = require('node:fs/promises')
const { resolve } = require('node:path')
const { call } = require('../../arb-client.cjs')
const { patchIntegrity } = require('../../arb-hash.cjs')

const decide = (...args) => call('arb.patchFile', args)
const { O_DIRECTORY, O_NOFOLLOW, O_NONBLOCK, O_RDWR, O_RDONLY, O_WRONLY, O_CREAT, O_EXCL } = constants
const directory = O_DIRECTORY | O_RDONLY | O_NOFOLLOW
const child = (dir, name) => '/proc/self/fd/' + dir + '/' + name
const stat = path => lstatSync(path, { bigint: true, throwIfNoEntry: false })
const unsafe = file => Object.assign(new Error('unsafe patch target: ' + file), { code: 'EPATCHUNSAFE', file })

// Linux development adapter. Only exact components approved by Lean are
// appended to cwd. Walk the cwd too, since the OS would otherwise follow
// a symlink in an intermediate component. Release each descriptor in turn.
const parent = async (cwd, parts, prepare, run) => {
  const path = resolve(cwd).split('/').filter(Boolean).concat(parts.slice(0, -1))
  let dir = openSync('/', directory)
  try {
    for (const [index, name] of path.entries()) {
      const entry = child(dir, name)
      const info = stat(entry)
      if (info?.isSymbolicLink()) {
        throw unsafe(parts.join('/'))
      }
      if (prepare && !info?.isDirectory()) {
        prepare()
        // With several components missing, recursive mkdir needs a
        // lookup turn before any directory can appear. Probe the
        // already-open parent instead of following unchecked components.
        if (index + 1 < path.length) {
          await access(child(dir, '.'))
        }
        try {
          await mkdir(entry)
        } catch (er) {
          // Expose the requested path, never the internal descriptor.
          er.path = '/' + path.slice(0, index + 1).join('/')
          er.message = er.message.replace(entry, () => er.path)
          throw er
        }
      }
      const next = openSync(entry, directory)
      const previous = dir
      dir = next
      closeSync(previous)
    }
    return await run(child(dir, parts.at(-1)), dir)
  } finally {
    closeSync(dir)
  }
}

const create = async (cwd, parts, file) => {
  // Walk once. Before the first missing component, validate the hunk
  // synchronously, then queue mkdir while still holding its parent fd.
  // If the full parent exists, check the target before applying the hunk.
  let bytes
  const prepare = () => { bytes ??= decide('apply', file, null) }
  return parent(cwd, parts, prepare, async (path, dir) => {
    if (bytes === undefined) {
      bytes = decide('apply', file, stat(path) ? '' : null)
      // The original first awaits the parent even if it already exists.
      await access(child(dir, '.'))
    }
    const fd = await open(path, O_CREAT | O_WRONLY | O_EXCL | O_NOFOLLOW)
    try {
      await fd.writeFile(bytes)
    } finally {
      await fd.close()
    }
  })
}

const valid = meta => meta.isFile() && meta.nlink === 1n && meta.size <= 67108864n && !(meta.mode & 0o7000n)
const same = (a, b) => b && a.dev === b.dev && a.ino === b.ino && a.ctimeNs === b.ctimeNs

const existing = async (path, parts, file, remove) => {
  const before = stat(path)
  if (!before) {
    return decide('apply', file, null)
  }
  if (!valid(before)) {
    throw unsafe(parts.join('/'))
  }
  const fd = await open(path, (remove ? O_RDONLY : O_RDWR) | O_NOFOLLOW | O_NONBLOCK)
  try {
    if (!same(before, await fd.stat({ bigint: true }))) {
      throw unsafe(parts.join('/'))
    }
    const output = decide('apply', file, await fd.readFile('utf8'))
    if (!same(before, stat(path))) {
      throw unsafe(parts.join('/'))
    }
    if (remove) {
      await unlink(path)
    } else {
      // Reading advanced the descriptor offset. Use explicit positions
      // for writes, including short writes. Leave existing mode intact.
      const bytes = Buffer.from(output)
      for (let i = 0; i < bytes.length;) {
        const { bytesWritten: n } = await fd.write(bytes, i, bytes.length - i, i)
        if (!n) {
          throw new Error('short patch write')
        }
        i += n
      }
      await fd.truncate(bytes.length)
    }
  } finally {
    await fd.close()
  }
}

const change = async (cwd, file, [action, parts]) => {
  try {
    if (action === 'create') {
      return await create(cwd, parts, file)
    }
    return await parent(cwd, parts, false, path => existing(path, parts, file, action === 'delete'))
  } catch (cause) {
    if ((cause.code === 'ENOENT' || cause.code === 'ENOTDIR') && action !== 'create') {
      return decide('apply', file, null)
    }
    if (cause.code === 'ENOTDIR' || cause.code === 'ELOOP') {
      throw unsafe(parts.join('/'))
    }
    if (cause.code?.startsWith('EPATCH')) {
      throw cause
    }
    throw Object.assign(new Error('failed to apply patch: ' + cause.message), { code: 'EPATCHFAILED', cause })
  }
}

const applyPatchToDir = async ({ patch, cwd }) => {
  for (const file of decide('parse', patch.toString('utf8'))) {
    const entry = decide('inspect', file)
    if (entry) {
      await change(cwd, file, entry)
    }
  }
}

module.exports = { applyPatchToDir, patchIntegrity }
