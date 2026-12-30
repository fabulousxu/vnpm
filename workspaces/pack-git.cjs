'use strict'

const lifecycle = require('./pack-git-prepare.cjs')
const { resolve } = require('node:path')
const { homedir } = require('node:os')
const { call, problem } = require('./bridge.cjs')
const { send } = require('./binary.cjs')
const { log } = require('./log.cjs')
const { sendPrepared } = require('./registry.cjs')
const { prepare } = require('./tree-options.cjs')
const { steps } = require('./pack-directory.cjs')
const picker = require('./pack-pick.cjs')
const { GitPathspecError, GitConnectionError, GitUnknownError } = require('./git.cjs')
const source = require('./pack-source.cjs')
const remote = require('./pack-remote.cjs')
const store = require('./pack-store.cjs')
const download = require('./pack-download.cjs')

// Only forward numeric timing options. Do not serialize arbitrary
// caller objects (including other registry or transport settings).
const numeric = (obj, keys) => Object.fromEntries(keys
  .map(key => [key, obj[key]])
  .filter(([, value]) => Number.isFinite(value)))

const retrySettings = opts => {
  const { retry } = opts
  if (retry == null) {
    return numeric(opts, ['fetchRetries', 'fetchRetryFactor', 'fetchRetryMintimeout', 'fetchRetryMaxtimeout'])
  }
  if (Array.isArray(retry)) {
    return { retry: retry.map(value => Number.isFinite(value) ? value : null) }
  }
  return {
    retry: {
      ...numeric(retry, ['retries', 'factor', 'minTimeout', 'maxTimeout', 'maxRetryTime']),
      forever: !!retry.forever || retry.retries === Infinity,
    },
  }
}

const report = messages => {
  for (const message of messages) {
    process.emit('log', 'silly', 'git', message)
  }
}

const network = async (request, method, data, body, dir) => {
  let packet
  try {
    packet = await request(method, data, body, dir)
  } catch (error) {
    if (error.gitEvents) {
      report(error.gitEvents)
      delete error.gitEvents
    }
    if (error.gitFailure) {
      const [connection, fields, limit] = error.gitFailure
      const failure = connection
        ? new GitConnectionError(error.message, limit)
        : new GitUnknownError(error.message)
      throw Object.assign(failure, fields)
    }
    throw error
  }
  if (packet.metadata?.gitEvents) {
    report(packet.metadata.gitEvents)
    return { metadata: packet.metadata.value, body: packet.body }
  }
  return packet
}

const plan = async (raw, opts, root, claim) => {
  const policy = source.policies(opts)
  const input = [process.cwd(), homedir(), raw, policy, root]
  const entry = await call('pack.git', input)
  for (const message of entry.warnings) {
    log.warn('npm-package-arg', message)
  }
  if (entry.network) {
    policy.gitRetry = retrySettings(opts)
  }
  policy.preparation = lifecycle.settings(opts, source.cutoff(opts))
  if (claim) {
    // The hosted transport skips the package claim. Enforce it locally
    // on the actual npm archive, after repacking.
    log.warn('skipping integrity check for git dependency ' + entry.fetch)
  }
  return { input, ...entry }
}

const hosted = async (job, opts, session) => {
  if (!job.target) {
    throw problem('EGIT', 'Expected a pinned hosted Git archive')
  }
  const { prepared, options } = await remote.prepare(job.target, remote.publicOptions(opts), null)
  // Record completion at stream end. An invalid header is diagnosed
  // before the HTTP report, as with the upstream streaming parser.
  let complete
  const onReply = (...args) => { complete = args }
  const report = () => {
    if (complete) {
      const event = complete
      complete = undefined
      process.emit('log', ...event)
    }
  }
  let res
  try {
    res = await sendPrepared({ ...prepared, fixed: true, onReply }, options)
  } catch (error) {
    if (typeof error.statusCode === 'number' && error.statusCode >= 400 && error.statusCode < 600) {
      return objects(job, opts, false, String(error.statusCode), session)
    }
    throw error
  }
  const { cache, dir, rules } = session
  try {
    const bytes = await remote.collect(res.body)
    const args = [job.input, cache, rules]
    let packet
    try {
      packet = await send('pack.gitArchive', args, bytes, dir)
    } catch (error) {
      if (!error.retryGit) {
        throw error
      }
      log.warn('tar', 'TAR_BAD_ARCHIVE: Unrecognized archive format')
      process.emit('log', 'silly', 'tar', {
        recoverable: false, cwd: dir, code: error.code, tarCode: error.code,
      })
      report()
      return await objects(job, opts, false, null, { ...session, prefix: bytes.subarray(0, 512) })
    }
    return packet
  } finally {
    report()
  }
}

const objects = async (job, opts, first, recovery, archive, request = send) => {
  const cache = first ? download.cacheDir(opts) : archive.cache
  const rules = first ? '' : archive.rules
  try {
    const args = [job.input, cache, rules, picker.settings(opts)]
    if (job.network) {
      const ca = opts.cafile ? resolve(opts.cafile) : ''
      const data = [...args, !!opts.offline, ca, job.hint ?? null]
      const shallow = opts.gitShallow === false ? false : opts.gitShallow ? true : null
      job.transport = { ca, shallow, retry: job.input[3].gitRetry }
      const input = [data, shallow, job.hint !== undefined]
      if (recovery !== undefined) {
        const { metadata: [warnings, hint], body } = await network(send, 'pack.gitFallback', [input, recovery],
          archive.prefix, archive.dir)
        job.hint = hint
        return { metadata: warnings, body }
      }
      return await network(request, 'pack.gitNetwork', input, undefined, archive?.dir)
    }
    return await request('pack.gitStore', args, undefined, archive?.dir)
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
  const cache = download.cacheDir(opts)
  const packet = await lifecycle.workspace(cache, async stage => {
    const events = []
    const rules = await source.globalRules(opts.globalIgnoreFile, (...event) => events.push(event))
    const session = { cache, rules, ...stage }
    const data = job.target ? await hosted(job, opts, session) : await objects(job, opts, false, undefined, session)
    if (!Array.isArray(data.metadata)) {
      if (data.body.length) {
        throw problem('EAPIPROTOCOL', 'Unexpected Git preparation bytes')
      }
      return lifecycle.finish(stage, data.metadata, opts)
    }
    prepare({ path: cache })
    for (const event of events) {
      process.emit('log', ...event)
    }
    return data
  })
  for (const warning of packet.metadata) {
    log.warn(...warning)
  }
  return source.verified(source.compress(packet.body), job.resolved ?? job.from, job.from, claim, opts)
}

const manifest = async (job, opts) => {
  await download.begin(opts)
  if (!job.target) {
    const { metadata: pkg } = await objects(job, opts, true)
    if (job.transport) {
      job.transport.sourceHint = pkg.sourceHint
    }
    return { pkg, resolved: pkg.resolved, pin: null, claim: pkg.claim, hint: pkg.hint, transport: job.transport }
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
