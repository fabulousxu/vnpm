'use strict'

const { call: callSync } = require('../../config-client.cjs')

const equal = (a, b) => {
  if (!Array.isArray(a) || !Array.isArray(b)) {
    return a === b
  }
  if (a.length !== b.length) {
    return false
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) {
      return false
    }
  }
  return true
}

const encode = value => {
  if (Array.isArray(value)) {
    return value.map(encode).join('\n\n')
  }
  if (value === null || value === undefined || value === false) {
    return ''
  }
  return typeof value === 'object' ? null : String(value)
}

const setEnvs = config => {
  const { env, defaults, definitions, list: [cli, inherited] } = config
  env.INIT_CWD = process.cwd()
  const local = new Set(Object.keys(cli))
  const present = new Set(Object.keys(inherited))
  const keys = []
  for (const key in cli) {
    keys.push(key)
  }
  // Compute policy without serializing any of the values. Definitions and
  // values can be accessors, so consume them in the original key order.
  const [targets, table] = callSync('config.export', keys)
  for (const [i, key] of keys.entries()) {
    const { deprecated, envExport } = definitions[key] || {}
    if (deprecated || envExport === false) {
      continue
    }
    const fallback = equal(defaults[key], cli[key])
    const same = fallback && equal(inherited[key], cli[key])
    const bits = Number(fallback) + 2 * same + 4 * local.has(key) + 8 * present.has(key)
    if (table[bits]) {
      const value = encode(cli[key])
      if (targets[i] !== null && value !== null) {
        env[targets[i].toLowerCase()] = value
      }
    }
  }
  env.HOME = config.home
  env.npm_config_global_prefix = config.globalPrefix
  env.npm_config_local_prefix = config.localPrefix
  if (cli.editor) {
    env.EDITOR = cli.editor
  }
  if (cli['node-options']) {
    env.NODE_OPTIONS = cli['node-options']
  }
  env.npm_config_node_gyp = cli['node-gyp']
  env.npm_config_npm_version = cli['npm-version'] || 'unknown'
  env.npm_execpath = config.npmBin
  env.NODE = env.npm_node_execpath = config.execPath
}

module.exports = setEnvs
