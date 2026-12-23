'use strict'

const { constants, openSync, closeSync, lstatSync } = require('node:fs')
const { open, rename, unlink } = require('node:fs/promises')
const { basename, dirname, resolve } = require('node:path')
const { randomUUID } = require('node:crypto')
const { call } = require('./arb-client.cjs')
const { problem } = require('./bridge.cjs')
const { send } = require('./binary.cjs')

const mask = process.umask()
const pending = new Map()
const directory = constants.O_DIRECTORY | constants.O_RDONLY | constants.O_NOFOLLOW
const read = constants.O_RDONLY | constants.O_NONBLOCK | constants.O_NOFOLLOW
const stat = file => lstatSync(file, { bigint: true, throwIfNoEntry: false })
const unsafe = () => problem('EUNSAFEBIN', 'Unsupported package executable')
const same = (a, b) => b && a.ino === b.ino && a.dev === b.dev && a.ctimeNs === b.ctimeNs

// Linux development adapter. Use descriptor-relative names for the
// entire operation, including the temporary file and the final rename.
const parent = async (file, visit) => {
  let fd = openSync('/', directory)
  try {
    for (const part of dirname(file).split('/').filter(Boolean)) {
      const next = '/proc/self/fd/' + fd + '/' + part
      const info = stat(next)
      if (!info) {
        return false
      }
      if (!info.isDirectory()) {
        throw unsafe()
      }
      const prior = fd
      fd = openSync(next, directory)
      closeSync(prior)
    }
    return await visit('/proc/self/fd/' + fd + '/' + basename(file))
  } finally {
    closeSync(fd)
  }
}

const replace = async (path, initial, mode, original) => {
  const { body } = await send('arb.repairBin', null, original)
  const next = dirname(path) + '/.vnpm-' + randomUUID()
  const out = await open(next, 'wx', 0o600)
  try {
    try {
      await out.writeFile(body)
      await out.chmod(mode)
      await out.sync()
    } finally {
      await out.close()
    }
    if (!same(initial, stat(path))) {
      throw unsafe()
    }
    await rename(next, path)
  } catch (error) {
    await unlink(next)
    throw error
  }
}

const visit = async (path, link) => {
  const before = stat(path)
  if (!before) {
    return false
  }
  if (before.isDirectory()) {
    return link()
  }
  if (!before.isFile() || before.nlink !== 1n || before.size > 67108864n || (before.mode & 0o7000n)) {
    throw unsafe()
  }
  const fd = await open(path, read)
  try {
    if (!same(before, await fd.stat({ bigint: true }))) {
      throw unsafe()
    }
    if (!await link()) {
      return false
    }
    const head = Buffer.alloc(Math.min(Number(before.size), 2048))
    const { bytesRead } = await fd.read(head, 0, head.length, 0)
    if (bytesRead !== head.length || !same(before, stat(path))) {
      throw unsafe()
    }
    const current = Number(before.mode & 0o777n)
    const [mode, repair] = call('arb.binFile', [current, mask, head.toString('latin1')])
    if (repair) {
      await replace(path, before, mode, await fd.readFile())
    } else if (current !== mode) {
      await fd.chmod(mode)
    }
    return true
  } finally {
    await fd.close()
  }
}

// Different bin names may share one executable. Serialize their mode
// and first-line updates without merging the link requests themselves.
const source = async (root, relative, link) => {
  const file = resolve(root, call('arb.binFile', ['path', relative]))
  const run = () => parent(file, path => visit(path, link))
  const prior = pending.get(file)
  const task = prior ? prior.then(run, run) : run()
  pending.set(file, task)
  try {
    return await task
  } finally {
    if (pending.get(file) === task) {
      pending.delete(file)
    }
  }
}

module.exports = { source, parent, stat }
