'use strict'

const { resolve } = require('node:path')
const { call } = require('../../arb-client.cjs')
const { parse, recover } = require('../../arb-spec.cjs')

module.exports = function consistentResolve (resolved, fromPath, toPath, relPaths = false) {
  if (!resolved) {
    return null
  }
  let spec
  try {
    spec = parse(resolved, fromPath)
  } catch (error) {
    recover(error)
    return resolved
  }
  const { type, hosted, rawSpec, fetchSpec } = spec
  const relative = (type === 'file' || type === 'directory') && relPaths && toPath
  if (relative && typeof toPath !== 'string') {
    return resolved
  }
  const [op, value] = call('arb.resolution', ['format', type, !!hosted, !!hosted?.auth,
    hosted?.default === 'https', rawSpec === '*', fetchSpec || '', relative ? resolve(toPath) : null])
  if (op === 'hosted') {
    return 'git+' + hosted[value]({ noCommittish: false })
  }
  return op === 'file' ? value : spec[value]
}
