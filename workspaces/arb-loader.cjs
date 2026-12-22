'use strict'

const { registerHooks } = require('node:module')
const { pathToFileURL } = require('node:url')
const { callSync, problem } = require('./bridge.cjs')
const { discover, read } = require('./arb-discovery.cjs')
const { hashFile } = require('./arb-hash.cjs')

const sources = new WeakMap()
const snapshot = instance => [instance.root, instance.path, instance.format, instance.hash]
const ownURL = pathToFileURL(__filename).href

const initialize = (instance, { root, extensionFile = null } = {}) => {
  const selected = root ? discover(root, extensionFile) : null
  instance.root = root
  instance.path = selected?.path ?? null
  instance.format = selected?.format ?? null
  instance.hash = selected ? hashFile(selected.format, selected.bytes) : null
  instance.present = !!selected
  if (selected) {
    sources.set(instance, snapshot(instance))
  }
}

const load = async instance => {
  if (!instance.present) {
    return
  }
  const saved = sources.get(instance)
  if (!saved) {
    throw problem('ESTALE', 'No extension was discovered')
  }
  const [, path, tag] = saved
  const bytes = read(path)
  const digest = bytes ? hashFile(tag, bytes) : ''
  const [format, query] = callSync('arb.loader', ['load', saved, snapshot(instance), digest])

  // The root module receives precisely the bytes just hashed. Only
  // explicitly trusted project code may use load(). Relative imports
  // have normal host semantics and are outside this snapshot.
  const url = pathToFileURL(path).href + query
  const esm = format === 'module'
  const specifier = esm ? url : path
  const hooks = registerHooks({
    resolve (request, context, next) {
      if (request === specifier && context.parentURL === ownURL) {
        return { url, format, shortCircuit: true }
      }
      return next(request, context)
    },
    load (id, context, next) {
      if (id === url) {
        return { source: bytes, format, shortCircuit: true }
      }
      return next(id, context)
    },
  })
  let mod
  try {
    if (esm) {
      mod = await import(url)
    } else {
      delete require.cache[path]
      mod = require(path)
    }
  } finally {
    hooks.deregister()
  }
  const direct = mod?.transformManifest
  const fallback = direct == null ? mod?.default?.transformManifest : undefined
  const pick = callSync('arb.loader', ['export',
    direct == null ? null : typeof direct === 'function', typeof fallback === 'function'])
  return pick ? direct : fallback
}

module.exports = { initialize, load }
