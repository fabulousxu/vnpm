'use strict'

const { resolve } = require('node:path')
const { stat } = require('node:fs/promises')
const { call, unpack, problem } = require('./bridge.cjs')
const { call: callSync } = require('./config-client.cjs')
const { read } = require('./config-store.cjs')
const { loadFile } = require('./config-load.cjs')
const { events: { log } } = require('./config-io.cjs')
const document = require('./document.cjs')

const malformed = async file => {
  try {
    if (!await document.read(file)) {
      throw new Error('Can not normalize without content')
    }
  } catch (err) {
    if (err.code === 'EJSONPARSE') {
      err.message = 'Invalid package.json: ' + err.toString()
    }
    throw err
  }
  throw problem('ESTALE', 'A failed workspace manifest could not be reproduced')
}

const local = async config => {
  const selected = read(config, 'prefix', 'cli')
  if (selected) {
    config.localPrefix = selected
    return
  }
  const disable = read(config, 'workspaces', 'cli') === false ||
    !!read(config, 'global') || read(config, 'location') === 'global'
  const [dir, pkg, status] = await call('config.discover', [resolve(config.cwd),
    config.excludeNpmCwd ? config.npmPath : null, config.localPrefix || null, disable])
  config.localPrefix = dir ?? config.cwd
  if (pkg !== null) {
    config.localPackage = pkg
  }
  if (!status) {
    return
  }
  const [kind, value, warn] = status
  if (kind === 'manifest') {
    return malformed(value)
  }
  if (kind === 'failure') {
    unpack(['vnpm/1', false, value])
  }
  if (warn) {
    log.warn('config', 'ignoring workspace config at ' + dir + '/.npmrc')
  }
  config.data.get('default').data.workspace = [dir]
  config.localPrefix = value
  config.localPackage = true
  log.info('config', 'found workspace root at ' + value)
}

const project = async config => {
  await config.loadLocalPrefix()
  if (config.localPackage == null) {
    config.localPackage = await stat(resolve(config.localPrefix, 'package.json'))
      .then(info => info.isFile(), () => false)
  }
  const global = read(config, 'global') === true || read(config, 'location') === 'global'
  const file = resolve(config.localPrefix, '.npmrc')
  const ignore = callSync('config.project', [global, !global && file === read(config, 'userconfig')])
  if (ignore !== null) {
    config.data.get('project').source = ignore
    config.sources.set(ignore, 'project')
    return
  }
  await loadFile(config, file, 'project')
}

module.exports = { local, project }
