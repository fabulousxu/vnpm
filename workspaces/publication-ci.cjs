'use strict'

const { callSync, problem } = require('./bridge.cjs')

const environment = () => {
  const [values, flags] = callSync('publish.ciFields', null)
  const input = Object.create(null)
  for (const key of values) {
    if (process.env[key] !== undefined) {
      input[key] = String(process.env[key])
    }
  }
  for (const key of flags) {
    if (process.env[key] && input[key] === undefined) {
      input[key] = true
    }
  }
  return input
}

const endpoint = raw => {
  const url = new URL(raw)
  if (url.username || url.password || url.hash ||
      (url.protocol !== 'https:' && !(url.protocol === 'http:' && ['127.0.0.1', '[::1]'].includes(url.hostname)))) {
    throw problem('EPROVENANCE', 'Unsafe signing endpoint')
  }
}

// The signer has no use for registry credentials, a package body,
// local configuration or transport headers.
const signing = opts => {
  const result = {}
  if (process.env.ACTIONS_ID_TOKEN_REQUEST_URL) {
    endpoint(process.env.ACTIONS_ID_TOKEN_REQUEST_URL)
  }
  for (const key of ['fulcioURL', 'rekorURL', 'tsaServerURL']) {
    if (opts[key] !== undefined) {
      const raw = String(opts[key])
      endpoint(raw)
      result[key] = raw
    }
  }
  for (const key of ['identityToken', 'identityProvider', 'legacyCompatibility', 'tlogUpload', 'timeout', 'retry']) {
    if (opts[key] !== undefined) {
      result[key] = opts[key]
    }
  }
  return result
}

module.exports = { environment, signing }
