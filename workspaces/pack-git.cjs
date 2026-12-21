'use strict'

const { resolve } = require('node:path')
const { homedir } = require('node:os')
const { call, problem } = require('./bridge.cjs')
const { send } = require('./binary.cjs')
const { log } = require('./log.cjs')
const { sendPrepared } = require('./registry.cjs')
const { prepare } = require('./tree-options.cjs')
const { steps } = require('./pack-directory.cjs')
const picker = require('./pack-pick.cjs')
const { GitPathspecError } = require('./git.cjs')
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
  source.cutoff(opts)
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
  let res
  try {
    res = await sendPrepared({ ...prepared, fixed: true }, options)
  } catch (error) {
    if (typeof error.statusCode === 'number' && error.statusCode >= 400 && error.statusCode < 600) {
      return objects(job, opts, false, String(error.statusCode))
    }
    throw error
  }
  const bytes = await remote.collect(res.body)
  const cache = prepare({ path: download.cacheDir(opts) })
  const rules = await source.globalRules(opts.globalIgnoreFile)
  const args = [job.input, cache, rules]
  return send('pack.gitArchive', args, bytes)
}

const objects = async (job, opts, first, recovery) => {
  const path = download.cacheDir(opts)
  const cache = first ? path : prepare({ path })
  const rules = first ? '' : await source.globalRules(opts.globalIgnoreFile)
  try {
    const args = [job.input, cache, rules, picker.settings(opts)]
    if (job.network) {
      const ca = opts.cafile ? resolve(opts.cafile) : ''
      const data = [...args, !!opts.offline, ca, job.hint ?? null]
      const shallow = opts.gitShallow === false ? false : opts.gitShallow ? true : null
      const input = [data, shallow, job.hint !== undefined]
      if (recovery !== undefined) {
        const { metadata: [warnings, hint], body } = await send('pack.gitFallback', [input, recovery])
        job.hint = hint
        return { metadata: warnings, body }
      }
      return await send('pack.gitNetwork', input)
    }
    return await send('pack.gitStore', args)
  } catch (error) {
    if (error.pickIssue) {
      throw picker.failure(error.pickIssue, error.pickDoc, opts)
    }
    if (error.missingRef) {
      const ref = error.missingRef
      throw Object.assign(new GitPathspecError(error.message), {
        cmd: '/usr/bin/git', args: ['--no-replace-objects', 'checkout', ref], code: 1,
        signal: null, stdout: '',
        stderr: `error: pathspec '${ref}' did not match any file(s) known to git`,
      })
    }
    throw error
  }
}

const archive = async (job, opts, claim) => {
  const packet = job.target ? await hosted(job, opts) : await objects(job, opts, false)
  for (const warning of packet.metadata) {
    log.warn(...warning)
  }
  return source.verified(source.compress(packet.body), job.resolved ?? job.from, job.from, claim, opts)
}

const manifest = async (job, opts) => {
  await download.begin(opts)
  if (!job.target) {
    const { metadata: pkg } = await objects(job, opts, true)
    return { pkg, resolved: pkg.resolved, pin: null, claim: pkg.claim, hint: pkg.hint }
  }
  const claim = opts.integrity ? String(opts.integrity) : null
  const first = await archive(job, opts, claim)
  if (opts.cache) {
    await store.record(first, opts.cache, claim, opts)
  }
  const { metadata: [pkg, pin] } = await send('pack.inspect', null, first)
  return { pkg, pin, claim: first.integrity, resolved: first.resolved, hint: job.hint }
}

const build = async (raw, entry, opts) => {
  const first = await plan(raw, opts, true, opts.integrity)
  const info = await manifest(first, opts)
  const next = await plan(info.resolved, opts, false, info.claim)
  next.hint = info.hint
  const [, , late] = await steps(entry, opts.cache)
  const tarball = await archive(next, opts, info.claim)
  // Object-store manifests pin the commit. A hosted manifest has a
  // separate byte-level receipt from the first archive download.
  if (!info.pin && opts.integrity) {
    await source.verified(tarball, tarball.resolved, tarball.from, opts.integrity, opts)
  }
  const metadata = info.pin
    ? (await send('pack.release', info.pin, tarball)).metadata
    : tarball.integrity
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

module.exports = { plan, hosted, objects, archive, manifest, build }
