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

const globalRules = async file => {
  if (!file) {
    return ''
  }
  try {
    const rules = await readFile(file, 'utf8')
    if (rules) {
      process.emit('log', 'silly', 'global-ignore-file', `applied rules from ${file}`)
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

const verified = async (bytes, resolved, from, claim) => {
  const packet = await send('archive.verify', claim, bytes)
  return Object.assign(packet.body, { integrity: packet.metadata, resolved, from })
}

// Permissions use the manifest read just before prepare. Read the actual
// packlist and the manifest bytes from the filesystem after prepare.
const directory = async (dir, before, opts) => {
  if (opts.tree) {
    throw problem('ENOTSUP', 'Packing a caller-supplied inventory is unsupported')
  }
  prepare({ path: dir })
  const top = opts.prefix ? resolve(opts.prefix) : dir
  const members = opts.prefix && opts.workspaces ? opts.workspaces.map(p => resolve(p)) : []
  const rules = await globalRules(opts.globalIgnoreFile)
  const data = await send('pack.tar', [dir, before, top, members, rules])
  for (const warning of data.metadata) {
    log.warn(...warning)
  }
  return verified(compress(data.body), dir, 'file:' + dir, opts.integrity ?? null)
}

module.exports = { plan, policies, manifest, directory, verified, compress }
