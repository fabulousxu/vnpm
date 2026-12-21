'use strict'

const { callSync } = require('../../bridge.cjs')
const { applyRequest } = require('../../request.cjs')
const { receive } = require('../../receive.cjs')

const atom = item => {
  if (item === null || typeof item === 'string') {
    return item
  }
  return item === undefined ? [] : false
}

// npm-package-arg accepts a raw string, an already parsed request, or
// objects pointing at another request via .raw. Never send the whole object.
const pkgArg = value => {
  const seen = new Set()
  while (value && typeof value === 'object') {
    if (seen.has(value)) {
      throw new RangeError('Maximum call stack size exceeded')
    }
    seen.add(value)
    if (value.name && value.rawSpec) {
      const { name, rawSpec } = value
      if (typeof name === 'string' && typeof rawSpec === 'string') {
        return [name, rawSpec]
      }
      return [typeof name === 'string', `${name}`, `${rawSpec}`]
    }
    value = value.raw
  }
  return atom(value)
}

const levelArg = value => typeof value === 'string' ? value
  : typeof value === 'symbol' ? null : [String(value)]

const invoke = async (input, args) => {
  const [primary, retry] = callSync('access.plan', input)
  const issue = plan => receive(applyRequest(plan, args))
  try {
    const result = await issue(primary)
    return primary.reply === 'ignore' ? true : result
  } catch (error) {
    if (retry && retry[0] === error.code) {
      return issue(retry[1])
    }
    throw error
  }
}

const getCollaborators = async (pkg, options) =>
  invoke(['getCollaborators', pkgArg(pkg)], [pkg, options])
const getPackages = async (team, options) =>
  invoke(['getPackages', atom(team)], [team, options])
const getVisibility = async (pkg, options) =>
  invoke(['getVisibility', pkgArg(pkg)], [pkg, options])
const removePermissions = async (team, pkg, options) =>
  invoke(['removePermissions', atom(team), pkgArg(pkg)], [team, pkg, options])
const setAccess = async (pkg, access, options) =>
  invoke(['setAccess', pkgArg(pkg)], [pkg, access, options])
const setMfa = async (pkg, value, options) =>
  invoke(['setMfa', pkgArg(pkg), levelArg(value)], [pkg, value, options])
const setPermissions = async (team, pkg, mode, options) =>
  invoke(['setPermissions', atom(team), pkgArg(pkg)], [team, pkg, mode, options])

module.exports = {
  getCollaborators,
  getPackages,
  getVisibility,
  removePermissions,
  setAccess,
  setMfa,
  setPermissions,
}
