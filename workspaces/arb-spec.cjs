'use strict'

const { call } = require('./arb-client.cjs')
const { homedir } = require('node:os')
const { log } = require('./log.cjs')
const { Hosted } = require('./arb-hosted.cjs')

const slots = ['type', 'registry', 'where', 'raw', 'name', 'escapedName', 'scope', 'rawSpec',
  'saveSpec', 'fetchSpec', 'gitRange', 'gitCommittish', 'gitSubdir', 'hosted']

const nameError = (value, raw) => {
  const reason = value == null ? 'name cannot be ' + value : 'name must be a string'
  const message = `Invalid package name "${value}" of package "${raw}": ${reason}.`
  return Object.assign(new Error(message), { code: 'EINVALIDPACKAGENAME' })
}

class Result {
  constructor (fields) {
    for (const key of slots) {
      this[key] = Object.hasOwn(fields, key) ? fields[key] : undefined
    }
    if (fields.subSpec) {
      this.subSpec = new Result(fields.subSpec)
    }
  }

  setName (name) {
    if (typeof name !== 'string') {
      throw nameError(name, this.raw)
    }
    const fields = call('arb.spec', ['name', name, String(this.raw)])
    this.name = name
    this.scope = fields.scope
    this.escapedName = fields.escapedName
    return this
  }

  toString () {
    const parts = [this.name, this.saveSpec || this.fetchSpec || this.rawSpec]
      .filter(part => part != null && part !== '')
    return parts.length ? parts.join('@') : this.raw
  }

  toJSON () {
    const copy = { ...this }
    delete copy.hosted
    return copy
  }
}

const materialize = ([fields, hosted, warnings]) => {
  for (const warning of warnings) {
    log.warn('npm-package-arg', warning)
  }
  const result = new Result(fields)
  if (hosted) {
    result.hosted = Hosted.fromUrl(result.rawSpec, { noGitPlus: true, noCommittish: true })
    if (!result.hosted) {
      throw Object.assign(new Error('Unrepresentable hosted Git object'), { code: 'ENOTSUP' })
    }
  }
  return result
}

const decode = (mode, where, ...args) => {
  const cwd = process.cwd()
  try {
    return materialize(call('arb.spec', [mode, cwd, homedir(), where || cwd, ...args]))
  } catch (err) {
    if (err.name === 'URIError') {
      throw new URIError(err.message)
    }
    throw err
  }
}

const resolve = (name, spec, where) => {
  const raw = name ? name + '@' + spec : spec
  if (name && typeof name !== 'string') {
    throw nameError(name, raw)
  }
  if (spec && typeof spec !== 'string') {
    if (name) {
      call('arb.spec', ['name', name, raw])
    }
    throw new TypeError('spec.toLowerCase is not a function')
  }
  const result = decode('resolve', where, name || '', spec || '', String(raw))
  result.raw = raw
  return result
}

const parse = (arg, where) => {
  if (typeof arg === 'object') {
    if (arg instanceof Result && (!where || arg.where === where)) {
      return arg
    }
    return arg.name && arg.rawSpec
      ? resolve(arg.name, arg.rawSpec, where || arg.where)
      : parse(arg.raw, where || arg.where)
  }
  if (typeof arg !== 'string') {
    throw new TypeError(arg === undefined
      ? "Cannot read properties of undefined (reading 'indexOf')" : 'arg.indexOf is not a function')
  }
  return decode('parse', where, arg)
}

// Only bad package arguments and ordinary property access errors mean
// an unavailable spec. A failed transport must reach the caller.
const recover = error => {
  if (error?.code && !['EINVALIDTAGNAME', 'EINVALIDPACKAGENAME', 'ERR_INVALID_URL',
    'EUNSUPPORTEDPROTOCOL'].includes(error.code)) {
    throw error
  }
}

module.exports = { parse, resolve, materialize, recover }
