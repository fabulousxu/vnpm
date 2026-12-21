'use strict'

const { call, problem } = require('./bridge.cjs')
const { capacity } = require('./binary.cjs')
const { sendPrepared } = require('./registry.cjs')
const { config, hints, configure } = require('./registry-options.cjs')
const source = require('./pack-source.cjs')
const download = require('./pack-download.cjs')

const locate = async (entry, opts, claim) => {
  const target = await call('pack.remote', [
    entry.fetch, entry.name, opts.registry || 'https://registry.npmjs.org',
    opts.replaceRegistryHost || 'npmjs', '', claim == null ? null : String(claim),
    opts.defaultIntegrityAlgorithm || 'sha512',
  ])
  return { ...entry, fetch: target.resolved, target }
}

// A registry may point its tarball at another service. Pass only explicit,
// non-credential settings across that boundary. Header names are arbitrary,
// so filtering a few well-known names would not be sufficient.
const publicOptions = opts => ({
  retry: opts.retry, fetchRetries: opts.fetchRetries, fetchRetryFactor: opts.fetchRetryFactor,
  fetchRetryMintimeout: opts.fetchRetryMintimeout, fetchRetryMaxtimeout: opts.fetchRetryMaxtimeout,
  timeout: opts.timeout, cache: opts.cache, ca: opts.ca, signal: opts.signal,
  maxSockets: opts.maxSockets, offline: opts.offline,
  preferOnline: opts.preferOnline, preferOffline: opts.preferOffline,
})

const prepare = async (target, opts, scope) => {
  const identity = config(opts)
  const fields = hints(target.resolved, opts, identity)
  const [inherit, request, plan] = await call('pack.route', [scope, target.resolved, fields])
  const allowed = inherit ? opts : publicOptions(opts)
  const version = target.headers['pacote-version']
  const headers = {
    'user-agent': allowed.userAgent || `pacote/${version} node/${process.version}`,
    ...allowed.headers, ...target.headers,
    'pacote-pkg-id': allowed.pkgid || target.headers['pacote-pkg-id'], ...allowed.headers,
  }
  const options = {
    ...allowed, headers, spec: target.spec, integrity: target.headers['pacote-integrity'] || null,
    algorithms: [target.algorithm], method: 'GET', body: undefined, ignoreBody: false,
  }
  return { prepared: configure(options, identity, request, plan), options }
}

const collect = async (stream, limit = capacity) => {
  let length = 0
  const parts = []
  for await (const chunk of stream) {
    length += chunk.length
    if (length > limit) {
      stream.destroy()
      throw problem('EAPISIZE', 'Package archive exceeds size limit')
    }
    parts.push(chunk)
  }
  return Buffer.concat(parts, length)
}

// A remote without a cache or a claim need not emit an integrity event.
// Keep the local measurement separately even when the public value is null.
const measured = new WeakMap()
const transfer = async (entry, opts, integrity) => {
  const { prepared, options } = await prepare(entry.target, opts, entry.scope)
  const res = await sendPrepared(prepared, options)
  let emitted = null
  res.body.on('integrity', hash => { emitted = String(hash) })
  const bytes = await collect(res.body)
  const data = await source.verified(bytes, entry.fetch, entry.from, integrity || emitted, options)
  measured.set(data, data.integrity)
  if (!emitted && !integrity) {
    data.integrity = null
  }
  return data
}

const fetch = async (entry, opts, scope = null) => {
  const prepared = await locate(entry, opts, opts.integrity)
  prepared.scope = scope
  return download.load(prepared, opts, opts.integrity, transfer)
}

module.exports = { locate, prepare, collect, fetch, transfer, measured }
