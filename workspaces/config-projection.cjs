'use strict'

const { join } = require('node:path')
const { readFileSync } = require('node:fs')
const { parse } = require('node:querystring')
const { call: callSync } = require('./config-client.cjs')
const scripts = require('./config/lib/parse-allow-scripts-list.js')

const request = (kind, data) => callSync('config.projection', [kind, data])
const project = keys => new Map(request('keys', keys).map((row, i) => [keys[i], row]))

const certificates = (file, flat, name) => {
  let raw
  try {
    raw = readFileSync(file, 'utf8')
  } catch (error) {
    if (error.code === 'ENOENT') {
      return
    }
    throw error
  }
  if (raw) {
    flat[name] = request('ca', raw)
  }
}

// Reference identity and live JavaScript property accesses matter. The
// descriptor from Lean selects the output key and the required conversion.
const bind = ([op, dest, withLimit]) => ({
  flatten (key, obj, flat) {
    switch (op) {
      case 'copy':
        flat[dest] = obj[key]
        return
      case 'access': {
        const a = obj[key]
        flat[dest] = a === 'private' ? 'restricted' : a
        return
      }
      case 'scripts':
        flat[dest] = scripts(obj[key])
        return
      case 'cache':
        for (const [name, child] of Object.entries(dest)) {
          flat[name] = join(obj.cache, child)
        }
        return
      case 'max':
        if (obj[key] <= 0) {
          flat[dest] = true
        }
        return
      case 'min':
        if (obj[key] >= 9999) {
          flat[dest] = true
        }
        return
      case 'file':
        if (obj.cafile) {
          certificates(obj.cafile, flat, dest)
        }
        return
      case 'color':
        for (const [name, stream] of Object.entries(dest)) {
          flat[name] = !!obj.color && (obj.color === 'always' || !!process[stream].isTTY)
        }
        return
      case 'retry':
        flat.retry = flat.retry || {}
        flat.retry[dest] = obj[key]
        return
      case 'search':
        flat.search = flat.search || (withLimit ? { limit: 20 } : {})
        flat.search[dest || key] = dest === 'exclude' ? obj[key].toLowerCase()
          : dest === 'opts' ? parse(obj[key]) : obj[key]
        return
      case 'integer':
        flat[dest] = obj[key] && parseInt(obj[key], 10)
        return
      case 'silent':
        flat[dest] = obj[key] === 'silent'
        return
      case 'age': {
        const days = obj['min-release-age']
        if (days != null && !Object.hasOwn(obj, 'before')) {
          flat[dest] = days ? new Date(Date.now() - 86400000 * days) : null
        }
        return
      }
      case 'exclusions':
        flat[dest] = request('exclude', obj[key].flatMap(v => String(v)))
        return
      case 'proxy':
        flat[dest] = Array.isArray(obj[key]) ? obj[key].join(',') : obj[key]
        return
      case 'progress':
        flat[dest] = !!obj.progress && callSync('config.projection', [
          'progress', !!process.stdout.isTTY, !!process.stderr.isTTY, process.env.TERM === 'dumb',
        ])
        return
      case 'scope': {
        const value = obj[key]
        const scope = value && !/^@/.test(value) ? '@' + value : value
        flat[dest] = scope
        flat.projectScope = scope
        return
      }
      case 'shell':
        flat[dest] = obj[key] || undefined
        return
      default:
        throw new Error('Unknown config projection ' + op)
    }
  },
}).flatten

const projections = keys => {
  const known = project(keys)
  const lookup = key => known.get(key) || project([key]).get(key)
  const flatten = (key, obj, flat) => {
    flat[lookup(key)[0]] = obj[key]
  }
  return { known, flatten }
}

module.exports = { project, projections, bind }
