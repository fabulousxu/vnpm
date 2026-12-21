'use strict'

const { call, maxBuffer } = require('./bridge.cjs')
const { sendPrepared } = require('./registry.cjs')
const { config, hints, configure } = require('./registry-options.cjs')
const { FetchError } = require('./provider.cjs')
const { collect } = require('./pack-remote.cjs')

const metadata = async res => {
  const bytes = await collect(res.body, maxBuffer)
  let doc
  try {
    doc = JSON.parse(bytes.toString())
  } catch (error) {
    throw new FetchError(`invalid json response body at ${res.url} reason: ${error.message}`, 'invalid-json')
  }
  const length = res.headers.get('content-length')
  if (length) {
    doc._contentLength = Number(length)
  }
  return doc
}

const request = (entry, opts, signing) => {
  // Building the default child options serializes the cutoff immediately,
  // before any registry or cache access.
  if (opts.before && !opts.npmCliConfig) {
    if (typeof opts.before.toISOString !== 'function') {
      throw new TypeError('this.before.toISOString is not a function')
    }
    opts.before.toISOString()
  }
  const input = hints('', opts, config(opts))
  return call('pack.document', [
    entry.name, entry.rawSpec, input, !!opts.before, !!opts.fullMetadata, signing,
  ])
}

// A fallback repeats the cache lookup under the original key. Resolve
// credentials only on a miss. Never reuse a tarball integrity claim as
// an expected digest for a metadata response.
const read = async (ticket, opts) => {
  const memo = opts.packumentCache || null
  const { key, spec, plan, input } = ticket
  let fields = ticket.headers
  for (;;) {
    if (memo?.has(key)) {
      return memo.get(key)
    }
    try {
      const headers = {
        'user-agent': opts.userAgent || `pacote/${fields['pacote-version']} node/${process.version}`,
        ...opts.headers, ...fields,
      }
      const options = { ...opts, headers, spec, integrity: null, method: 'GET', body: undefined, ignoreBody: false }
      const res = await sendPrepared(configure(options, config(opts), input, plan), options)
      const doc = await metadata(res)
      memo?.set(key, doc)
      return doc
    } catch (error) {
      memo?.delete(key)
      if (error.code !== 'E404' || !ticket.fallback || fields === ticket.fallback) {
        throw error
      }
      fields = ticket.fallback
    }
  }
}

module.exports = { request, read, metadata }
