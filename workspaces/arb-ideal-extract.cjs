'use strict'

const { mkdtemp, realpath, rm, lstat } = require('node:fs/promises')
const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const { problem } = require('./bridge.cjs')
const { send } = require('./binary.cjs')
const { route } = require('./arb-ideal-fetch.cjs')
const download = require('./pack-download.cjs')
const source = require('./pack-source.cjs')
const registry = require('./pack-registry.cjs')
const file = require('./pack-file.cjs')
const remote = require('./pack-remote.cjs')
const git = require('./pack-git.cjs')
const active = new Map()

const unsafe = () => problem('EPACKUNSAFE', 'Expected a private package directory')

// Only the live callback may request extraction, once, into the same
// empty directory. Recheck identity before removing the temporary tree.
const withTmp = async (cache, options, visit) => {
  cache = resolve(cache)
  const stem = options.tmpPrefix || ''
  const start = call('arb.idealExtract', [cache, stem])
  await download.begin({ cache })
  const path = await mkdtemp(start)
  const stat = () => lstat(path, { bigint: true })
  const first = await stat()
  const check = async () => {
    const now = await stat()
    if (!now.isDirectory() || now.dev !== first.dev || now.ino !== first.ino ||
        await realpath(path) !== path) {
      throw unsafe()
    }
  }
  try {
    await check()
    active.set(path, { cache, stem, check })
    return await visit(path)
  } finally {
    active.delete(path)
    await check()
    await rm(path, { recursive: true })
  }
}

const fetch = async ([type, raw, entry], options) => {
  source.cutoff(options)
  switch (type) {
    case 'remote':
      return remote.fetch(entry, options)
    case 'file':
      return file.fetch(entry, options)
    case 'registry': {
      const info = await registry.manifest(entry, options)
      const target = await download.follow(info.resolved, options, true)
      const data = await remote.fetch(target, { ...options, integrity: info.claim }, info.registry)
      return Object.assign(data, { from: entry.from })
    }
    case 'directory': {
      const pkg = await source.manifest(entry.fetch, false)
      const data = await source.directory(entry.fetch, pkg, options)
      return Object.assign(data, { from: entry.from })
    }
    case 'git': {
      // Complete-tree inspection reads a resolved commit without running
      // preparation scripts from a dependency.
      const opts = { ...options, ignoreScripts: true }
      const job = await git.plan(raw, opts, false, opts.integrity)
      return git.archive(job, opts, opts.integrity)
    }
    default:
      throw problem('EAPIPROTOCOL', 'Unexpected package archive source')
  }
}

const extract = async (resolved, path, opts) => {
  const session = active.get(path)
  if (!session) {
    throw unsafe()
  }
  active.delete(path)
  const options = { ...opts }
  const claim = options.integrity ? String(options.integrity) : null
  const plan = route({ raw: resolved }, options)
  const bytes = await fetch(plan, options)
  await session.check()
  const input = [session.cache, session.stem, claim || bytes.integrity,
    String(options.umask & 0o777), String((options.fmode || 0o666) & 0o777),
    !!options.allowGitIgnore, plan[0] === 'file']
  await send('arb.idealExtract', input, bytes, path)
  return { resolved: bytes.resolved, integrity: bytes.integrity, from: bytes.from }
}

module.exports = { withTmp, extract }
