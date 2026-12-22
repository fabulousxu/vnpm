'use strict'

const { join, resolve } = require('node:path')
const { homedir } = require('node:os')
const { readFile } = require('node:fs/promises')
const { gzipSync, gunzipSync } = require('node:zlib')
const { call, problem } = require('./bridge.cjs')
const { send } = require('./binary.cjs')
const { read } = require('./document.cjs')
const { prepare } = require('./tree-options.cjs')
const { log } = require('./log.cjs')
const { verify } = require('./pack-digest.cjs')

const cutoff = opts => {
  // Building the default child options serializes the cutoff immediately,
  // before any registry or cache access.
  if (opts.before && !opts.npmCliConfig) {
    if (typeof opts.before.toISOString !== 'function') {
      throw new TypeError('this.before.toISOString is not a function')
    }
    return opts.before.toISOString()
  }
  return ''
}

const policies = opts => ({
  directory: opts.allowDirectory,
  file: opts.allowFile,
  git: opts.allowGit,
  registry: opts.allowRegistry,
  remote: opts.allowRemote,
})

const plan = (source, opts) => call('pack.plan', [
  process.cwd(), homedir(), source, policies(opts), !!opts.ignoreScripts, opts.dryRun === false,
])

const manifest = async (dir, initial) => {
  let data
  try {
    data = await read(join(dir, 'package.json'))
  } catch (error) {
    const reason = error.code === 'EJSONPARSE' ? 'Invalid' : 'Could not read'
    error.message = `${reason} package.json: ${error}`
    throw error
  }
  const [pkg, inspect] = await call('pack.manifest', [dir, data, initial])
  if (inspect) {
    await call('pack.check', prepare({ path: dir }))
  }
  for (const symbol of Object.getOwnPropertySymbols(data)) {
    pkg[symbol] = data[symbol]
  }
  return pkg
}

const globalRules = async (file, emit = (...args) => process.emit('log', ...args)) => {
  if (!file) {
    return ''
  }
  try {
    const rules = await readFile(file, 'utf8')
    if (rules) {
      emit('silly', 'global-ignore-file', `applied rules from ${file}`)
    }
    return rules
  } catch (e) {
    if (e.code !== 'ENOENT') {
      throw e
    }
    return ''
  }
}

const compress = bytes => {
  const data = gzipSync(bytes, { level: 9 })
  data[9] = 255
  if (!gunzipSync(data).equals(bytes)) {
    throw problem('TAR_BAD_ARCHIVE', 'gzip round trip failed')
  }
  return data
}

const verified = async (bytes, resolved, from, claim, opts) => {
  const packet = await verify(bytes, claim, opts)
  return Object.assign(packet.body, { integrity: packet.metadata, resolved, from })
}

// Permissions use the manifest read just before prepare. Read the actual
// packlist and the manifest bytes from the filesystem after prepare.
const entries = async (dir, before, opts, session = {}) => {
  if (opts.tree) {
    throw problem('ENOTSUP', 'Packing a caller-supplied inventory is unsupported')
  }
  // A transfer retry reuses its tree constructor. Recheck actual files
  // and links on every attempt, including after a second prepare.
  session.root ||= prepare({ path: dir })
  const top = opts.prefix ? resolve(opts.prefix) : session.root
  const members = opts.prefix && opts.workspaces ? opts.workspaces.map(p => resolve(p)) : []
  const rules = await globalRules(opts.globalIgnoreFile)
  let data
  try {
    data = await send('pack.tar', [dir, before, top, members, rules])
  } catch (error) {
    if (error.code === 'EJSONPARSE') {
      // Preserve JSONParseError and the original V8 SyntaxError if a
      // hook has left invalid JSON in the on-disk package.
      await manifest(dir, false)
    }
    throw error
  }
  return data
}

const directory = async (dir, before, opts, session) => {
  const data = await entries(dir, before, opts, session)
  for (const warning of data.metadata) {
    log.warn(...warning)
  }
  return verified(compress(data.body), dir, 'file:' + dir, opts.integrity ?? null, opts)
}

const retry = async (from, integrity, load) => {
  let repeated = false
  for (;;) {
    try {
      return await load()
    } catch (error) {
      const [warn, again] = await call('pack.retry', [String(error.code), repeated])
      if (warn) {
        log.warn('tarball', `tarball data for ${from} (${integrity}) seems to be corrupted. Trying again.`)
      }
      if (!again) {
        throw error
      }
      repeated = true
    }
  }
}

module.exports = { plan, cutoff, policies, globalRules, manifest, entries, directory, verified, compress, retry }
