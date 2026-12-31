'use strict'

const { resolve } = require('node:path')
const { homedir } = require('node:os')
const { call, maxBuffer, problem } = require('./bridge.cjs')
const { capacity } = require('./binary.cjs')
const { session } = require('./channel.cjs')
const { requestRaw, report } = require('./registry.cjs')
const { config, hints, configure } = require('./registry-options.cjs')
const { collect, publicOptions } = require('./pack-remote.cjs')
const { cutoff } = require('./pack-source.cjs')

const keys = [
  'defaultTag', 'offline', 'preferOffline', 'preferOnline', 'replaceRegistryHost',
  'installLinks', 'binLinks', 'strictAllowScripts', 'foregroundScripts', 'scriptShell',
  'ignoreScripts', 'packageLock', 'lockfileVersion', 'savePrefix', 'formatPackageLock',
  'omit', 'installStrategy', 'legacyPeerDeps', 'strictPeerDeps', 'preferDedupe', 'includeStaged',
  'omitLockfileRegistryResolved', 'engineStrict', 'cpu', 'os', 'libc', 'force',
  'allowDirectory', 'allowFile', 'allowGit', 'allowRegistry', 'allowRemote',
]
const canonical = value => {
  const url = new URL(value)
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password ||
      url.search || url.hash || url.href.includes('?') || url.href.includes('#')) {
    throw problem('ERR_INVALID_URL', 'Invalid registry URL')
  }
  return url.href
}

// Project only installation settings. Credentials, arbitrary headers,
// agent objects and callbacks stay in the calling process.
const settings = opts => {
  const registries = Object.fromEntries(Object.keys(opts)
    .filter(k => k.startsWith('@') && k.endsWith(':registry') && opts[k])
    .map(k => [k, canonical(opts[k])]))
  const allowScripts = Object.fromEntries(Object.entries(opts.allowScripts || {})
    .filter(([, value]) => typeof value === 'boolean'))
  const options = Object.fromEntries(keys.map(k => [k, opts[k]]))
  return {
    ...options, before: cutoff(opts) || undefined,
    registry: canonical(opts.registry || 'https://registry.npmjs.org/'), registries, allowScripts,
    dangerouslyAllowAllScripts: opts.dangerouslyAllowAllScripts === true,
    audit: !!opts.audit,
  }
}

const privateHeader = /^(authorization|proxy-authorization|cookie|set-cookie|npm-otp)$/i

// Only a registry selected by this caller can carry private options.
// A public read still uses the normal redirect and size checks. The
// resolver owns conditional reads, cache insertion and digest checks.
const reader = (opts, policy) => async (url, scope, fields) => {
  if (policy.offline) {
    throw problem('ENOTCACHED', 'Cannot request a package in offline mode')
  }
  if (scope !== null && ![policy.registry, ...Object.values(policy.registries)].includes(scope)) {
    throw problem('EAPIPROTOCOL', 'Unknown package registry')
  }
  const begin = Date.now()
  const selected = scope === null ? publicOptions(opts) : opts
  const identity = config(selected)
  const req = hints(url, selected, identity)
  const [inherit, input, plan] = await call('pack.route', [scope, url, req])
  const allowed = inherit ? selected : publicOptions(selected)
  const headers = {
    'user-agent': allowed.userAgent || 'pacote/' + fields['pacote-version'] + ' node/' + process.version,
    ...allowed.headers, ...fields,
  }
  const options = { ...allowed, headers, method: 'GET', query: undefined, body: undefined,
    integrity: null, cache: undefined, ignoreBody: false }
  const target = configure(options, identity, input, plan)
  target.mode = 'no-store'
  const res = await requestRaw(target, options)
  const limit = fields['pacote-req-type'] === 'packument' ? maxBuffer : capacity
  const body = await collect(res.body, limit)
  report(res, 'GET', begin)
  return { address: res.url, status: res.status, reason: res.statusText, body,
    headers: Array.from(res.headers).filter(([name]) => !privateHeader.test(name)) }
}

const run = (method, cache, add, opts, owned, git = []) => {
  const config = settings(opts)
  if (git.length) {
    config.gitManifests = git
    // This stays on the control socket, outside the environment used
    // to install packages and run their scripts.
    if (git.some(([, , , transport]) => transport)) {
      config.gitAgent = process.env.SSH_AUTH_SOCK
    }
  }
  const dir = resolve(opts.cache || resolve(homedir(), '.npm/_cacache'))
  const fetch = reader(opts, config)
  const read = owned ? async (...args) => {
    await owned()
    const reply = await fetch(...args)
    await owned()
    return reply
  } : fetch
  return session(method, [cache.key, cache.path, dir, add, config], read).catch(error => {
    // Script exit status can be numeric or null. The envelope's code is a string.
    if (error.code === 'EAPISCRIPT' && Object.hasOwn(error, 'childCode')) {
      error.code = error.childCode
      delete error.childCode
    }
    throw error
  })
}

module.exports = { run, reader, settings }
