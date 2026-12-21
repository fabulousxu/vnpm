'use strict'

const { homedir } = require('node:os')
const { call, problem } = require('./bridge.cjs')
const { send } = require('./binary.cjs')
const { log } = require('./log.cjs')
const { sendPrepared } = require('./registry.cjs')
const { prepare } = require('./tree-options.cjs')
const { steps } = require('./pack-directory.cjs')
const source = require('./pack-source.cjs')
const remote = require('./pack-remote.cjs')
const store = require('./pack-store.cjs')
const download = require('./pack-download.cjs')

const plan = async (raw, opts, root, claim) => {
  const input = [process.cwd(), homedir(), raw, source.policies(opts), root]
  const entry = await call('pack.git', input)
  for (const message of entry.warnings) {
    log.warn('npm-package-arg', message)
  }
  if (claim) {
    // The hosted transport skips the package claim. Enforce it locally
    // on the actual npm archive, after repacking.
    log.warn('skipping integrity check for git dependency ' + entry.fetch)
  }
  return { input, ...entry }
}

const hosted = async (job, opts) => {
  if (!job.target) {
    throw problem('EGIT', 'Expected a pinned hosted Git archive')
  }
  const { prepared, options } = await remote.prepare(job.target, remote.publicOptions(opts), null)
  const res = await sendPrepared({ ...prepared, fixed: true }, options)
  const bytes = await remote.collect(res.body)
  const cache = prepare({ path: download.cacheDir(opts) })
  const rules = await source.globalRules(opts.globalIgnoreFile)
  const args = [job.input, cache, rules]
  return send('pack.gitArchive', args, bytes)
}

const archive = async (job, opts, claim) => {
  const packet = await hosted(job, opts)
  for (const warning of packet.metadata) {
    log.warn(...warning)
  }
  return source.verified(source.compress(packet.body), job.resolved, job.from, claim, opts)
}

const manifest = async (job, opts) => {
  await download.begin(opts)
  const claim = opts.integrity ? String(opts.integrity) : null
  const first = await archive(job, opts, claim)
  if (opts.cache) {
    await store.record(first, opts.cache, claim, opts)
  }
  const { metadata: [pkg, pin] } = await send('pack.inspect', null, first)
  return { pkg, pin, claim: first.integrity, resolved: first.resolved }
}

const build = async (raw, entry, opts) => {
  const first = await plan(raw, opts, true, opts.integrity)
  const info = await manifest(first, opts)
  const next = await plan(info.resolved, opts, false, info.claim)
  const [, , late] = await steps(entry, opts.cache)
  const tarball = await archive(next, opts, info.claim)
  const { metadata } = await send('pack.release', info.pin, tarball)
  for (const event of late) {
    if (event === 'cache') {
      await store.record(tarball, opts.cache, null, opts)
    } else if (event === 'write') {
      await store.write(tarball, info.pkg, opts.packDestination, opts.dryRun, metadata)
    } else {
      throw problem('EAPIPROTOCOL', 'Unexpected Git pack action')
    }
  }
  return tarball
}

module.exports = { plan, hosted, archive, manifest, build }
