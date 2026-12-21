'use strict'

const { readFileSync } = require('node:fs')
const { parse } = require('node:querystring')
const { format, URL } = require('node:url')
const { callSync } = require('./bridge.cjs')

const userAgent = 'npm-registry-fetch@20.0.1/node@' + process.version + '+' +
  process.arch + ' (' + process.platform + ')'
const authKey = /^\/\/[^?#]+:(?:_authToken|_auth|_password|username|certfile|keyfile)$/

const config = opts => {
  const forced = opts.forceAuth
  if (!forced) {
    return opts
  }
  return {
    ...forced,
    _authToken: forced._authToken || forced.token,
    _auth: forced._auth || forced.auth,
    _password: forced._password || forced.password,
  }
}

const hints = (path, opts, source) => {
  const fields = Object.keys(source).filter(key => (authKey.test(key) || (opts.forceAuth &&
    ['_authToken', '_auth', '_password', 'username', 'certfile', 'keyfile'].includes(key))) && source[key])
  const registries = Object.fromEntries(Object.keys(opts)
    .filter(key => key.startsWith('@') && key.endsWith(':registry') && opts[key])
    .map(key => [key, opts[key]]))
  return {
    path, fields, registries,
    registry: opts.registry || '',
    method: opts.method || 'GET',
    scope: opts.scope,
    spec: opts.spec ? String(opts.spec) : '',
    force: Boolean(opts.forceAuth),
    cache: Boolean(opts.cache),
    offline: Boolean(opts.offline),
    preferOffline: Boolean(opts.preferOffline),
    preferOnline: Boolean(opts.preferOnline),
  }
}

const readKey = path => {
  try {
    return readFileSync(path, 'utf8')
  } catch (error) {
    if (error.code !== 'ENOENT') {
      throw error
    }
    return null
  }
}

const applyAuth = (plan, source, headers) => {
  if (plan === null) {
    return {}
  }
  const [key, scheme, files] = plan
  if (scheme === 'bearer') {
    headers.authorization = 'Bearer ' + source[key + '_authToken']
  } else if (scheme === 'basic') {
    headers.authorization = 'Basic ' + source[key + '_auth']
  } else if (scheme === 'pair') {
    const password = Buffer.from(source[key + '_password'], 'base64').toString('utf8')
    const pair = source[key + 'username'] + ':' + password
    headers.authorization = 'Basic ' + Buffer.from(pair).toString('base64')
  }
  if (files) {
    const cert = readKey(source[key + 'certfile'])
    const privateKey = readKey(source[key + 'keyfile'])
    if (cert && privateKey) {
      return { cert, key: privateKey }
    }
  }
  return {}
}

const prepare = (path, opts) => {
  const source = config(opts)
  const input = hints(path, opts, source)
  return configure(opts, source, input, callSync('registry.plan', input))
}

const configure = (opts, source, input, plan) => {
  const target = new URL(plan.url)
  if (target.href !== plan.url) {
    throw Object.assign(new TypeError('Ambiguous registry URL'), { code: 'ERR_INVALID_URL' })
  }
  const headers = { 'user-agent': opts.userAgent === undefined ? userAgent : opts.userAgent, ...opts.headers }
  for (const [name, field] of Object.entries({
    'npm-auth-type': 'authType', 'npm-scope': 'scope', 'npm-session': 'npmSession', 'npm-command': 'npmCommand',
  })) {
    if (opts[field]) {
      headers[name] = opts[field]
    }
  }
  const tls = applyAuth(plan.auth, source, headers)
  if (opts.otp) {
    headers['npm-otp'] = opts.otp
  }
  if (opts.query) {
    const query = typeof opts.query === 'string' ? parse(opts.query) : opts.query
    for (const [key, value] of Object.entries(query)) {
      if (value !== undefined) {
        target.searchParams.set(key, value)
      }
    }
  }
  return { ...plan, url: format(target), headers, tls, input }
}

module.exports = { prepare, config, hints, configure }
