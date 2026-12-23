'use strict'

const { dirname, join, resolve } = require('node:path')
const { homedir } = require('node:os')
const { call: callSync } = require('./config-client.cjs')
const { batch } = require('./config-field.cjs')
const { nopt, ini, events: { log } } = require('./config-io.cjs')
const { readFile } = require('node:fs/promises')
const { remember } = require('./config-save.cjs')
const { read, deprecated } = require('./config-store.cjs')
const replace = require('./config/lib/env-replace.js')

const assign = (config, where, key, input) => {
  const name = replace(key, config.env)
  const value = config.parseField(input, name)
  if (where !== 'default') {
    deprecated(config, name)
    const exclusive = config.definitions[key]?.exclusive
    if (exclusive) {
      for (const other of exclusive) {
        const unset = config.isDefault(other)
        const cli = !unset && where === 'env' && Object.hasOwn(config.data.get('cli').data, other)
        if (!callSync('config.exclusive', [where, key, other, unset, cli])) {
          return
        }
      }
    }
  }
  if (where !== 'default' || key === 'npm-version') {
    config.checkUnknown(where, key, config.data.get(where).source)
  }
  config.data.get(where).data[name] = value
}

const install = (config, raw, where, source, error) => {
  const item = config.data.get(where)
  if (item.source || config.sources.has(source)) {
    callSync('config.register', [where, source, item.source || null, config.sources.get(source) ?? null])
  }
  item.source = source
  config.sources.set(source, where)
  if (error) {
    item.loadError = error
    if (error.code !== 'ENOENT') {
      log.verbose('config', 'error loading ' + where + ' config', error)
    }
  } else {
    item.raw = raw
    const entries = Object.entries(raw)
    batch(config, entries, () => {
      for (const [key, value] of entries) {
        assign(config, where, key, value)
      }
    })
  }
}

const loadFile = async (config, file, where) => {
  log.silly('config', 'load:file:' + file)
  let raw
  try {
    raw = await readFile(file, 'utf8')
  } catch (err) {
    install(config, null, where, file, err)
    remember(config.data.get(where), file, undefined, err)
    return
  }
  const obj = ini.parse(raw)
  if (where === 'project' && obj.prefix) {
    log.error('config', 'prefix cannot be changed from project config: ' + file + '.')
  }
  install(config, obj, where, file)
  remember(config.data.get(where), file, raw)
}

const globalPrefix = config => {
  const active = !!config.globalPrefix
  const env = config.env
  const supplied = !active && !!env.PREFIX
  const windows = config.platform === 'win32'
  const staged = !active && !supplied && !windows && !!env.DESTDIR
  const source = callSync('config.global', [active, supplied, windows, staged])
  if (source === 'env') {
    return env.PREFIX
  }
  const parent = dirname(config.execPath)
  if (source === 'parent') {
    return parent
  }
  const directory = dirname(parent)
  return source === 'dest' ? join(env.DESTDIR, directory) : directory
}

const home = config => config.env.HOME || homedir()

const defaults = config => {
  config.loadGlobalPrefix()
  config.loadHome()
  const data = { ...config.defaults, prefix: config.globalPrefix }
  try {
    data['npm-version'] = require(resolve(config.npmPath, 'package.json')).version
  } catch (err) {
    if (!['MODULE_NOT_FOUND', 'EACCES', 'ENOENT', 'ENOTDIR', 'ERR_INVALID_PACKAGE_CONFIG'].includes(err.code) &&
        !(err instanceof SyntaxError)) {
      throw err
    }
  }
  install(config, data, 'default', 'default values')
  const layer = config.data.get('default').data
  for (const [key, name] of [['globalconfig', 'npmrc'], ['global-ignore-file', 'npmignore']]) {
    Object.defineProperty(layer, key, {
      configurable: true,
      enumerable: true,
      get: () => resolve(read(config, 'prefix'), 'etc', name),
      set: value => Object.defineProperty(layer, key, {
        configurable: true, enumerable: true, writable: true, value,
      }),
    })
  }
}

const environment = config => {
  const pairs = Object.entries(config.env)
  const names = callSync('config.environment', pairs.map(([key, val]) => [key, val === '']))
  const data = Object.create(null)
  for (const [i, key] of names.entries()) {
    if (key !== null) {
      data[key.startsWith('//') ? key : key.toLowerCase()] = pairs[i][1]
    }
  }
  install(config, data, 'env', 'environment')
}

const cli = config => {
  const names = Object.keys(config.shorthands)
  // Only send the names of matched shorthands. Option values may contain credentials.
  const matched = names.map(key => '-' + key).filter(arg => config.argv.includes(arg))
  callSync('config.flags', ['check', names, matched])
  const conf = nopt.lib.nopt(config.argv.slice(2), {
    types: config.types,
    shorthands: config.shorthands,
    typeDefs: nopt.typeDefs,
    invalidHandler: (key, value, type) =>
      config.invalidHandler(key, value, type, 'command line options', 'cli'),
    unknownHandler: (key, next) => config.unknownHandler(key, next),
    abbrevHandler: config.abbrevHandler,
  })
  config.parsedArgv = conf.argv
  delete conf.argv
  install(config, conf, 'cli', 'command line options')
}

module.exports = { loadFile, globalPrefix, home, defaults, environment, cli }
