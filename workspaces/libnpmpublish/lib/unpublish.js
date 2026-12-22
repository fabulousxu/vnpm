'use strict'

const { call, problem } = require('../../bridge.cjs')
const { prepare } = require('../../registry-options.cjs')
const { sendPrepared } = require('../../registry.cjs')

// Retain only the request, never a caller-supplied registry flag, path,
// escaped name, or target URL. Snapshot this data before the first await.
const request = spec => {
  const seen = new Set()
  let value = spec
  while (typeof value === 'object') {
    if (value === null) {
      throw new TypeError("Cannot read properties of null (reading 'name')")
    }
    if (seen.has(value)) {
      throw new RangeError('Maximum call stack size exceeded')
    }
    seen.add(value)
    const { name, rawSpec } = value
    if (name && rawSpec) {
      if (typeof name !== 'string' || typeof rawSpec !== 'string') {
        throw problem('EUNPUBLISH', 'Invalid package request')
      }
      return [name, rawSpec]
    }
    value = value.raw
  }
  if (value === undefined) {
    throw new TypeError("Cannot read properties of undefined (reading 'indexOf')")
  }
  if (typeof value !== 'string') {
    throw new TypeError('arg.indexOf is not a function')
  }
  return value
}

const unpublish = async (spec, opts) => {
  const raw = request(spec)
  const options = { ...opts }
  const [path, subject] = await call('withdraw.start', raw)
  options.spec = subject
  let base
  const send = (url, method, body) => {
    const read = method === 'GET'
    const input = { ...options, method, body, ignoreBody: !read,
      query: read ? { write: true } : undefined }
    if (read) {
      input.preferOnline = true
      input.preferOffline = false
    }
    const plan = prepare(url, input)
    if (base !== undefined && base !== plan.base) {
      throw problem('EUNPUBLISH', 'Registry changed during unpublish')
    }
    base = plan.base
    return sendPrepared({ ...plan, fixed: 'registry' }, input)
  }
  const read = async () => (await send(path, 'GET')).json()
  try {
    const pkg = await read()
    const [method, url, body, file] = await call('withdraw.plan', [raw, base, pkg, !!options.dryRun])
    if (method === 'skip') {
      return true
    }
    if (method !== 'DELETE' && method !== 'PUT') {
      throw problem('EAPIPROTOCOL', 'Unexpected unpublish operation')
    }
    await send(url, method, body)
    if (method === 'PUT') {
      const fresh = await read()
      const archive = await call('withdraw.remove', [raw, file, fresh])
      await send(archive, 'DELETE')
    }
    return true
  } catch (error) {
    if (error.code === 'E404' && error.statusCode === 404) {
      return true
    }
    throw error
  }
}

module.exports = unpublish
