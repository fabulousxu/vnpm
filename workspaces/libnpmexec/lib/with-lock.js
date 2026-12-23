'use strict'

const fs = require('node:fs')
const io = require('node:fs/promises')
const { setTimeout: armRetry, clearTimeout: cancelRetry } = require('node:timers')
const { isAbsolute, sep } = require('node:path')
const { onExit } = require('../../exec-io.cjs')
const { callSync, problem } = require('../../bridge.cjs')

const [first, pulse] = callSync('exec.lockStart', null)
const validate = require('../../exec-lease.cjs')
const held = new Set()
const compromised = () => problem('ECOMPROMISED', 'Lock compromised')
const busy = code => code === 'EBUSY' || code === 'EPERM'
const precise = { bigint: true }

const snapshot = stat => {
  if (stat.isDirectory && !stat.isDirectory()) {
    throw problem('ENOTDIR', 'Expected a lock directory')
  }
  const ns = stat.mtimeNs ?? BigInt(Math.round(stat.mtimeMs * 1e6))
  return [String(stat.dev ?? ''), String(stat.ino ?? ''), String(ns), stat.mtimeNs !== undefined]
}
// Sample the filesystem on every check. The pure Lean verdict can be
// reused only for an identical pair of snapshots and the same liveness.
const checked = new WeakMap()
const same = (before, stat, active = true) => {
  const input = [active, before, snapshot(stat)]
  const key = JSON.stringify(input)
  const last = checked.get(before)
  if (last?.key === key) {
    return last.value
  }
  const value = callSync('exec.lockCheck', input)
  checked.set(before, { key, value })
  return value
}

// Descriptor-capable filesystems pin the original inode. Refuse links,
// and recheck the name as the last step before rmdir. A smaller injected
// filesystem interface can only supply path-based observations.
const named = (path, before) => {
  if (!fs.lstatSync) {
    return true
  }
  const stat = fs.lstatSync(path, { ...precise, throwIfNoEntry: false })
  if (!stat?.isDirectory() || !same(before, stat)) {
    return false
  }
  const last = fs.lstatSync(path, { ...precise, throwIfNoEntry: false })
  return last?.dev === stat.dev && last.ino === stat.ino && last.mtimeNs === stat.mtimeNs
}
const remove = (path, before) => {
  if (!named(path, before)) {
    return false
  }
  try {
    fs.rmdirSync(path)
    return true
  } catch (err) {
    if (err.code === 'ENOENT') {
      // A path-only remover may report that cleanup has already happened.
      // A descriptor-backed deletion must still match the observed lock.
      return !fs.lstatSync
    }
    throw err
  }
}
const contend = async (path, delay) => {
  let stat
  try {
    stat = await io.stat(path, precise)
  } catch (err) {
    if (err.code !== 'ENOENT') {
      throw err
    }
    if (fs.lstatSync?.(path, { throwIfNoEntry: false })?.isSymbolicLink()) {
      throw problem('ELOOP', 'Unexpected lock link')
    }
    return first
  }
  const before = snapshot(stat)
  // Backoff starts at the observation. Do not add the time spent in
  // the synchronous Lean inspection to every retry interval.
  let retry
  const elapsed = new Promise(resolve => { retry = armRetry(resolve, delay) })
  try {
    const [expired, next] = callSync('exec.lockInspect', [String(Date.now()), String(delay), before])
    if (fs.lstatSync?.(path, { throwIfNoEntry: false })?.isSymbolicLink()) {
      throw problem('ELOOP', 'Unexpected lock link')
    }
    if (expired) {
      try {
        remove(path, before)
        return first
      } catch (err) {
        if (!busy(err.code)) {
          throw err
        }
      }
    }
    await elapsed
    return next
  } finally {
    cancelRetry(retry)
  }
}

const claim = async raw => {
  // Keep the user's spelling in the first mkdir error. Anchor subsequent
  // operations without resolving .. across a possible symlink.
  const path = isAbsolute(raw) ? raw : process.cwd() + sep + raw
  let request = raw
  let delay = first
  for (;;) {
    try {
      await io.mkdir(request)
      break
    } catch (err) {
      if (!busy(err.code) && err.code !== 'EEXIST') {
        throw err
      }
      request = path
      delay = await contend(path, delay)
    }
  }
  let fd
  try {
    if (fs.openSync) {
      fd = fs.openSync(path, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_DIRECTORY)
    }
    const before = snapshot(await io.stat(path, precise))
    if (fd !== undefined && (!same(before, fs.fstatSync(fd, precise)) || !named(path, before))) {
      throw compromised()
    }
    return { fd, path, before, controller: new AbortController() }
  } catch {
    if (fd !== undefined) {
      fs.closeSync(fd)
    }
    throw compromised()
  }
}

const schedule = item => {
  item.timer = setTimeout(async () => {
    try {
      const { path, before, fd } = item
      const latest = await io.stat(path, precise)
      if (!same(before, latest, held.has(item))) {
        throw compromised()
      }
      const seconds = Math.round(Date.now() / 1000)
      if (fd !== undefined) {
        if (!same(before, fs.fstatSync(fd, precise)) || !named(path, before)) {
          throw compromised()
        }
        fs.futimesSync(fd, seconds, seconds)
        item.before = snapshot(fs.fstatSync(fd, precise))
      } else {
        await io.utimes(path, seconds, seconds)
        item.before = [before[0], before[1], String(BigInt(seconds) * 1000000000n), before[3]]
      }
      if (held.has(item)) {
        schedule(item)
      }
    } catch {
      if (held.has(item)) {
        item.controller.abort()
      }
    }
  }, pulse).unref()
}

const release = item => {
  if (!held.delete(item)) {
    return
  }
  clearTimeout(item.timer)
  try {
    if (item.controller.signal.aborted || !remove(item.path, item.before)) {
      throw compromised()
    }
  } finally {
    if (item.fd !== undefined) {
      fs.closeSync(item.fd)
    }
  }
}

let detach
const onShutdown = () => {
  for (const item of held) {
    try {
      release(item)
    } catch (err) {
      process.emitWarning(err)
    }
  }
}

async function withLock (lockPath, cb) {
  const item = await claim(lockPath)
  if (!held.size) {
    try {
      detach = onExit(onShutdown)
    } catch (err) {
      held.add(item)
      release(item)
      throw err
    }
  }
  held.add(item)
  schedule(item)
  const { signal } = item.controller
  validate.set(signal, () => {
    if (!held.has(item) || !named(item.path, item.before)) {
      throw compromised()
    }
  })
  let abort
  const lost = new Promise((_, reject) => {
    abort = () => reject(compromised())
    signal.addEventListener('abort', abort, { once: true })
  })
  try {
    return await Promise.race([lost, Promise.resolve().then(() => cb(signal))])
  } finally {
    validate.delete(signal)
    signal.removeEventListener('abort', abort)
    try {
      release(item)
    } finally {
      if (!held.size) {
        detach?.()
        detach = undefined
      }
    }
  }
}

module.exports = withLock
