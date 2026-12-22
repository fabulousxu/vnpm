'use strict'

const { relative } = require('node:path')
const { call } = require('../../arb-client.cjs')
const { parse, resolve, recover } = require('../../arb-spec.cjs')
const fromPath = require('./from-path.js')

const decide = (...input) => call('arb.validity', input)
const text = value => typeof value === 'string' ? value : ''
const satisfies = (version, rule) => {
  if (!version || typeof rule !== 'string') {
    return false
  }
  if (typeof version === 'string') {
    return decide('version', version, rule)
  }
  const how = decide('foreign', rule)
  if (how === 'prerelease') {
    return !version.prerelease.length
  }
  if (how === 'invalid') {
    throw new TypeError('Invalid version. Must be a string. Got type "' + typeof version + '".')
  }
  return false
}

const remember = (error, child, spec, parent) => {
  error.dependency = child.name
  error.requested = spec
  parent.errors.push(error)
  return false
}

const matchesLink = (child, spec, parent) => {
  const link = !!child.isLink
  const install = !!parent.installLinks
  const action = decide('link', install, install && !!child.isWorkspace, link)
  if (action !== 'paths') {
    return action
  }
  const from = child.realpath
  const to = spec.fetchSpec
  if (typeof from !== 'string' || typeof to !== 'string') {
    // Preserve the host's path argument diagnostics.
    return relative(from, to) === ''
  }
  return decide('paths', process.cwd(), from, to)
}

// Custom .replace methods and TypeErrors are observable on foreign
// objects. Use the original property names without re-reading getters.
const replaceResolved = child => child.resolved.replace(/\\/g, '/')
const replaceFetch = requested => requested.fetchSpec.replace(/\\/g, '/')

const matchesFile = (child, spec) => {
  if (child.isLink) {
    return false
  }
  if (child.resolved) {
    const resolved = child.resolved
    const left = typeof resolved === 'string' ? resolved : replaceResolved({ resolved })
    const fetchSpec = spec.fetchSpec
    const right = typeof fetchSpec === 'string' ? fetchSpec : replaceFetch({ fetchSpec })
    return typeof left === 'string' && decide('file', left, String(right))
  }
  return child.package._requested ? child.package._requested.saveSpec === spec.saveSpec : false
}

const locked = (keys, child, parent) => {
  const record = parent.root?.meta?.data?.packages?.[parent.location]
  if (record) {
    for (const key of keys) {
      const raw = record[key]?.[child.name]
      if (raw) {
        try {
          const parsed = resolve(child.name, raw, parent.realpath)
          return parsed.type === 'git' ? parsed.gitCommittish || '' : null
        } catch (error) {
          recover(error)
          break
        }
      }
    }
  }
  return null
}

const matchesGit = (child, spec, parent) => {
  const resolved = parse(child.resolved || '')
  const host = resolved.hosted
  const wanted = spec.hosted
  const pin = decide('pin', String(spec.gitCommittish || ''))
  const options = { noCommittish: !pin }
  if (host ? wanted?.ssh(options) !== host.ssh(options) : resolved.fetchSpec !== spec.fetchSpec) {
    return false
  }
  const step = decide('repo', pin, !!spec.gitRange)
  if (step === 'version') {
    return satisfies(child.package.version, spec.gitRange)
  }
  if (step === true) {
    return true
  }
  const prior = locked(step, child, parent)
  if (prior === null) {
    return true
  }
  const commit = spec.gitCommittish || ''
  return typeof commit === 'string' && decide('locked', commit, prior)
}

// Only evaluate the getters named by the selected branch. Keep direct
// JavaScript identity checks for non-serializable values and aliases.
const matches = (child, request, parent) => {
  let spec = request
  if (typeof spec === 'string') {
    try {
      spec = resolve(child.name, spec || '*', fromPath(parent, parent.edgesOut.get(child.name)))
    } catch (error) {
      recover(error)
      return remember(error, child, spec, parent)
    }
  }
  const [op, key, rhs] = decide('request', spec ? text(spec.type) : null)
  switch (op) {
    case 'check':
      return (key !== undefined && spec.fetchSpec === key) || satisfies(child.version, spec.fetchSpec)
    case 'link':
      return matchesLink(child, spec, parent)
    case 'archive':
      return matchesFile(child, spec)
    case 'target':
      return matches(child, spec[key], parent)
    case 'sourceType':
      return child[key] && decide('tag', parse(child[key]).type)
    case 'same':
      return child[key] === spec[rhs]
    case 'repository':
      return matchesGit(child, spec, parent)
    case 'error':
      return remember(new Error(key), child, request, parent)
  }
}

module.exports = (child, requested, accept, requestor) =>
  matches(child, requested, requestor) || (typeof accept === 'string' && matches(child, accept, requestor))
