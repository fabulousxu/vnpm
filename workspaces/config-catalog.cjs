'use strict'

const { createRequire } = require('node:module')
const { join } = require('node:path')
const { networkInterfaces } = require('node:os')
const { root } = require('./child.cjs')
const { call: callSync } = require('./config-client.cjs')
const ci = require('./config-ci.cjs')
const types = require('./config/lib/type-defs.js')
const { entries } = require('./config/catalog.json')

const gyp = () => {
  let path
  try {
    path = createRequire(join(root, 'package.json')).resolve('node-gyp/bin/node-gyp.js')
  } catch (error) {
    if (error.code !== 'MODULE_NOT_FOUND') {
      throw error
    }
    return ''
  }
  if (path !== join(root, 'node_modules/node-gyp/bin/node-gyp.js')) {
    throw new Error('Expected the pinned node-gyp binary')
  }
  return path
}

const addresses = () => {
  try {
    return [null, ...Object.values(networkInterfaces()).flatMap(list => list.map(item => item.address))]
  } catch {
    return [null]
  }
}
const decode = value => Array.isArray(value) ? value.map(decode)
  : value?.ctor ? types[value.ctor].type : value

module.exports = () => {
  const env = {}
  for (const k of ['EDITOR', 'VISUAL', 'SYSTEMROOT', 'ComSpec', 'SHELL', 'NO_COLOR',
    'LC_ALL', 'LC_CTYPE', 'LANG', 'NODE_ENV', 'TERM', 'LOCALAPPDATA']) {
    env[k] = process.env[k]
  }
  const [defaults, shorthands, nerfDarts, proxyEnv] = callSync('config.catalog', [
    process.platform === 'win32', !!ci.isCI, !!process.stdout.isTTY, !!process.stderr.isTTY, gyp(), env,
  ])
  const rows = structuredClone(entries)
  for (const [key, fields] of rows) {
    if (!Object.hasOwn(defaults, key)) {
      throw new Error('Missing configuration default: ' + key)
    }
    if (defaults[key]?.infinite) {
      defaults[key] = Infinity
    }
    fields.default = defaults[key]
    fields.type = key === 'local-address' ? addresses() : decode(fields.type)
  }
  return { defaults, shorthands, nerfDarts, proxyEnv, rows }
}
