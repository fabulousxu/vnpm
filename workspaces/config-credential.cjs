'use strict'

const { callSync } = require('./bridge.cjs')
const scope = require('./config/lib/nerf-dart.js')
const plan = args => callSync('config.credential', args)
const alternatives = plan(['read'])

const clear = (config, uri, level) => {
  const base = scope(uri)
  const same = base === scope(config.get('registry'))
  for (const [bound, key] of plan(['clear', same])) {
    config.delete(bound ? base + ':' + key : key, level)
  }
}

const set = (config, uri, { token, username, password, certfile, keyfile }) => {
  const base = scope(uri)
  const values = { token, username, password, certfile, keyfile }
  for (const [action, key, field] of plan(['set', ...Object.values(values).map(Boolean)])) {
    if (action === 'fail') {
      throw new Error(key)
    }
    const name = base + ':' + key
    if (action === 'delete') {
      config.delete(name, 'user')
    } else {
      const value = field === 'password' ? Buffer.from(password, 'utf8').toString('base64') : values[field]
      config.set(name, value, 'user')
    }
  }
}

const get = (config, uri) => {
  const base = scope(uri)
  const read = key => config.get(base + ':' + key)
  const result = {}
  const email = read('email') || config.get('email')
  if (email) {
    result.email = email
  }
  const certfile = read('certfile')
  const keyfile = read('keyfile')
  if (certfile && keyfile) {
    result.certfile = certfile
    result.keyfile = keyfile
  }
  for (const [kind, keys] of alternatives) {
    const fields = keys.map(read)
    if (!fields.every(Boolean)) {
      continue
    }
    if (kind === 'token') {
      result.token = fields[0]
    } else if (kind === 'pair') {
      result.username = fields[0]
      result.password = Buffer.from(fields[1], 'base64').toString('utf8')
      result.auth = Buffer.from(`${result.username}:${result.password}`).toString('base64')
    } else {
      const [name, ...parts] = Buffer.from(fields[0], 'base64').toString('utf8').split(':')
      result.username = name
      result.password = parts.join(':')
      result.auth = fields[0]
    }
    break
  }
  return result
}

module.exports = { clear, set, get }
