'use strict'

const { homedir } = require('node:os')
const { call } = require('./arb-client.cjs')
const { problem } = require('./bridge.cjs')
const { send } = require('./binary.cjs')
const { normalize } = require('./arb-manifest.cjs')
const source = require('./pack-source.cjs')
const download = require('./pack-download.cjs')
const registry = require('./pack-registry.cjs')
const file = require('./pack-file.cjs')
const remote = require('./pack-remote.cjs')
const git = require('./pack-git.cjs')
const store = require('./pack-store.cjs')

const step = args => call('arb.idealFetch', args)

// Pass the request and base back to the parser. Derived fields such as
// fetchSpec and resolved are never used to select another source.
const route = (spec, opts) => {
  const name = spec.name || null
  return step([process.cwd(), homedir(), spec.where || opts.where || '', name,
    name ? spec.rawSpec : spec.raw, source.policies(opts), !!opts._isRoot])
}

const unpack = ([pkg, newline, indent]) => {
  if (Array.isArray(pkg.scripts)) {
    for (const key in pkg.scripts) {
      if (pkg.scripts[key] === null) {
        delete pkg.scripts[key]
      }
    }
  }
  pkg[Symbol.for('newline')] = newline
  pkg[Symbol.for('indent')] = indent
  return pkg
}

const archive = async bytes => {
  const { metadata } = await send('arb.idealArchive', null, bytes)
  return { ...unpack(metadata), _integrity: bytes.integrity, _resolved: bytes.resolved, _from: bytes.from }
}

const gitRead = (method, data) => send('arb.gitManifest', [method, data])

const fromGit = async (raw, opts) => {
  const job = await git.plan(raw, opts, true, opts.integrity)
  await download.begin(opts)
  if (job.target) {
    const bytes = await git.archive(job, opts, null)
    if (opts.cache) {
      await store.record(bytes, opts.cache, null, opts)
    }
    return archive(bytes)
  }
  const { metadata } = await git.objects(job, opts, true, undefined, undefined, gitRead)
  return { ...unpack(metadata), _resolved: metadata[3], _from: job.from }
}

const manifest = async (spec, opts) => {
  const [type, raw, entry] = route(spec, opts)
  source.cutoff(opts)
  switch (type) {
    case 'registry':
      return (await registry.manifest(entry, opts)).pkg
    case 'directory': {
      const { content } = await normalize(entry.fetch)
      const integrity = opts.integrity ? step(String(opts.integrity)) : null
      return { ...content, _integrity: integrity, _resolved: entry.fetch, _from: entry.from }
    }
    case 'git':
      return fromGit(raw, opts)
    case 'remote':
    case 'file':
      await download.begin(opts)
      return archive(await (type === 'file' ? file : remote).fetch(entry, opts))
    default:
      throw problem('EAPIPROTOCOL', 'Unexpected ideal tree source')
  }
}

module.exports = { manifest, route }
