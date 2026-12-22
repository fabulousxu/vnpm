'use strict'

const { resolve } = require('node:path')
const { homedir } = require('node:os')
const { call, problem } = require('./bridge.cjs')
const source = require('./pack-source.cjs')

// Read the original request from an npm-package-arg shaped value. Never
// follow a supplied fetchSpec/resolved field or accept a claimed type.
const input = async (arg, opts, diff = false) => {
  const seen = new Set()
  let base
  let name = null
  let raw = arg
  while (typeof raw === 'object') {
    if (raw === null) {
      throw new TypeError("Cannot read properties of null (reading 'name')")
    }
    if (seen.has(raw)) {
      throw new RangeError('Maximum call stack size exceeded')
    }
    seen.add(raw)
    base ||= raw.where
    if (raw.name && raw.rawSpec) {
      name = raw.name
      raw = raw.rawSpec
      if (typeof name !== 'string') {
        throw problem('EINVALIDPACKAGENAME',
          `Invalid package name "${name}" of package "${name}@${raw}": name must be a string.`)
      }
      if (typeof raw !== 'string') {
        throw new TypeError('spec.toLowerCase is not a function')
      }
      break
    }
    raw = raw.raw
  }
  if (raw === undefined) {
    throw new TypeError("Cannot read properties of undefined (reading 'indexOf')")
  }
  if (typeof raw !== 'string') {
    throw new TypeError('arg.indexOf is not a function')
  }
  if (diff) {
    base ||= opts.where
  }
  const invalidBase = base && typeof base !== 'string'
  const fields = [process.cwd(), homedir(), invalidBase ? '' : base || '', name, raw, source.policies(opts)]
  const plan = diff ? await call('diff.input', fields) :
    await call('pack.input', [...fields, !!opts.ignoreScripts, opts.dryRun === false])
  const [type, request, entry] = plan
  if (invalidBase && (type === 'file' || type === 'directory')) {
    try {
      resolve(base)
    } catch (originalError) {
      const { rawSpec, name: pkg } = entry
      const spec = { type, where: base, raw: request }
      if (pkg) {
        spec.name = pkg
        spec.escapedName = pkg.replace('/', '%2f')
        if (pkg.startsWith('@')) {
          spec.scope = pkg.slice(0, pkg.indexOf('/'))
        }
      }
      spec.rawSpec = rawSpec
      throw Object.assign(new Error('Invalid file: URL, must comply with RFC 8089'),
        { raw: rawSpec, spec, where: base, originalError })
    }
  }
  return plan
}

module.exports = input
