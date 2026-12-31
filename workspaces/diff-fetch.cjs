'use strict'

const { homedir } = require('node:os')
const { call, problem } = require('./bridge.cjs')
const { send } = require('./binary.cjs')
const input = require('./pack-input.cjs')
const source = require('./pack-source.cjs')
const directory = require('./pack-directory.cjs')
const file = require('./pack-file.cjs')
const remote = require('./pack-remote.cjs')
const registry = require('./pack-registry.cjs')
const git = require('./pack-git.cjs')
const { settings } = require('./pack-git-prepare.cjs')
const download = require('./pack-download.cjs')
const store = require('./pack-store.cjs')
const { seal } = require('./pack-claims.cjs')

// Keep the first read separate from user-editable packuments. A second
// lookup for the same package may update the same version object.
const inspections = new WeakMap()
const inspect = async (kind, raw, entry, opts) => {
  switch (kind) {
    case 'directory':
      return { pkg: await source.manifest(entry.fetch, false), resolved: entry.fetch }
    case 'file':
      return download.manifest(entry, opts, file.fetch)
    case 'remote':
      return download.manifest(entry, opts, remote.fetch)
    case 'registry':
      return registry.manifest(entry, { ...opts, dryRun: false })
    case 'git':
      return git.manifest(await git.plan(raw, opts, true, opts.integrity), opts)
    default:
      throw problem('EAPIPROTOCOL', 'Unknown diff source')
  }
}

const manifest = async (spec, options) => {
  const opts = { ...options }
  const [kind, raw, entry] = await input(spec, opts, true)
  source.cutoff(opts)
  const info = await inspect(kind, raw, entry, opts)
  const { name, version, bin, _id } = info.pkg
  const result = Object.freeze({ name, version, bin, _id, _resolved: info.resolved, _from: entry.from })
  inspections.set(result, { kind, info })
  return result
}

const fromDirectory = (entry, opts) => {
  const state = {}
  const path = entry.fetch
  let before
  return download.load(entry, opts, opts.integrity, async (_, options, integrity) => {
    before ||= await source.manifest(path, false)
    if (entry.hooks) {
      await directory.prepare(path, before, options, integrity)
    }
    const data = await source.directory(path, before, { ...options, integrity }, state)
    if (options.cache) {
      await store.record(data, options.cache, integrity, options)
    }
    return data
  })
}

const fromGit = async (resolved, opts, info) => {
  const job = await git.plan(resolved, opts, opts._isRoot === true, opts.integrity)
  job.hint = info.hint
  const data = await git.archive(job, opts, opts.integrity)
  if (opts.cache) {
    await store.record(data, opts.cache, null, opts)
  }
  return data
}

const obtain = async (entry, opts, info, resolved) => {
  switch (entry.type) {
    case 'directory':
      return fromDirectory(entry, opts)
    case 'file':
      return file.fetch(entry, opts)
    case 'remote':
      return remote.fetch(entry, opts, info.registry)
    case 'git':
      return fromGit(resolved, opts, info)
    default:
      throw problem('EAPIPROTOCOL', 'Unknown resolved diff source')
  }
}

const tarball = async (resolved, opts, first) => {
  const snapshot = inspections.get(first)
  if (!snapshot) {
    throw problem('EDIFFSOURCE', 'Missing diff manifest inspection')
  }
  const { info, kind } = snapshot
  if (info.resolved !== resolved) {
    throw problem('EDIFFSOURCE', 'Resolved diff location changed')
  }
  const entry = await call('diff.transfer', [
    process.cwd(), homedir(), resolved, kind, source.policies(opts),
    settings(opts, source.cutoff(opts)), opts._isRoot === true,
  ])
  const data = await obtain(entry, opts, info, resolved)
  if (kind === 'registry') {
    await seal(info.input, data)
  } else if (info.pin) {
    await send('pack.release', info.pin, data)
  }
  return data
}

// Only the result of an actual inspection can attest a commit. Do not
// read a user-supplied _resolved getter or pass the whole options object.
const inspectedGit = pkg => {
  const snapshot = inspections.get(pkg)
  if (snapshot?.kind === 'git') {
    const { pin, resolved, hint, transport } = snapshot.info
    // A local object store explicitly marks the absent archive receipt.
    // A network inspection can omit the marker and carry its clone options.
    // An actual receipt always belongs to the hosted archive path.
    if (pin === null || (pin === undefined && transport)) {
      return [resolved, hint ?? null, transport ?? null]
    }
  }
}

module.exports = { manifest, tarball, inspectedGit }
