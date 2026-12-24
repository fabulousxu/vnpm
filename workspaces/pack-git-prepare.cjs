'use strict'

const { mkdtemp, realpath, rm, lstat } = require('node:fs/promises')
const { join, resolve } = require('node:path')
const { problem } = require('./bridge.cjs')
const { spawn } = require('./child.cjs')
const run = require('./run-script.cjs')
const source = require('./pack-source.cjs')

const installer = resolve(require('./runtime-root.cjs'), 'bin/vnpm')

// Keep policies out of the manifest. A non-boolean, inherited or
// JSON-coercible value is not permission to run package code.
const settings = (opts, before) => {
  const raw = Object.hasOwn(opts, 'allowScripts') && opts.allowScripts
  const allow = Object.create(null)
  if (raw && typeof raw === 'object' && !Array.isArray(raw)) {
    for (const [key, value] of Object.entries(raw)) {
      if (typeof value === 'boolean') {
        allow[key] = value
      }
    }
  }
  return {
    allow,
    ignore: !!opts.ignoreScripts,
    all: Object.hasOwn(opts, 'dangerouslyAllowAllScripts') && opts.dangerouslyAllowAllScripts === true,
    history: process.env._PACOTE_NO_PREPARE_,
    custom: !!(opts.npmBin || opts.npmInstallCmd || opts.npmCliConfig),
    offline: !!opts.offline,
    preferOffline: !!opts.preferOffline,
    preferOnline: !!opts.preferOnline,
    before,
  }
}

const unsafe = () => problem('EPACKUNSAFE', 'Git preparation directory changed')

// The parent creates the directory and removes only that same directory.
// Check stable identity again across both potentially mutating callbacks.
const workspace = async (cache, visit) => {
  const base = join(cache, 'tmp')
  if (await realpath(base) !== base) {
    throw unsafe()
  }
  const dir = await mkdtemp(join(base, 'git-clone'))
  const stat = () => lstat(dir, { bigint: true })
  const original = await stat()
  const check = async () => {
    const current = await stat()
    if (!current.isDirectory() || current.dev !== original.dev || current.ino !== original.ino ||
        await realpath(dir) !== dir) {
      throw unsafe()
    }
  }
  try {
    await check()
    return await visit({ dir, check })
  } finally {
    await check()
    await rm(dir, { recursive: true })
  }
}

const finish = async ({ dir, check }, action, opts) => {
  await check()
  if (action.history === null && action.args === null) {
    process.emit('log', 'info', 'prepare', 'skip prepare, already seen', action.resolved)
  } else if (typeof action.history === 'string' && Array.isArray(action.args)) {
    const env = { ...process.env, _PACOTE_NO_PREPARE_: action.history }
    await spawn(installer, action.args, { cwd: dir, env }, { message: 'git dep preparation failed' })
    await check()
  } else {
    throw problem('EAPIPROTOCOL', 'Invalid Git preparation action')
  }
  const pkg = await source.manifest(dir, false)
  if (pkg.scripts?.prepare) {
    const env = { npm_package_resolved: dir, npm_package_integrity: null }
    const stdio = opts.foregroundScripts ? 'inherit' : 'pipe'
    await run({ scriptShell: opts.scriptShell || undefined, path: dir, pkg, stdio, event: 'prepare', env })
    await check()
  }
  return source.entries(dir, pkg, opts)
}

module.exports = { settings, workspace, finish, installer }
