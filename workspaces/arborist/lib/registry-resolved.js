'use strict'

const { call } = require('../../arb-client.cjs')
const { parse, recover } = require('../../arb-spec.cjs')
const { Hosted } = require('../../arb-hosted.cjs')
const { getRegistryPackageNames } = require('./registry-package-name.js')

const decide = (...args) => call('arb.registry', args)
const projection = url => [url.protocol.slice(0, -1), url.host, url.pathname, !!(url.username || url.password)]

const registryResolved = (resolved, options) => {
  try {
    if (decide('source', parse(resolved).type)) {
      return resolved
    }
    const url = Hosted.parseUrl(resolved)
    const registry = new URL(options.registry)
    let source = null
    try {
      source = new URL(options.replaceRegistryHost)
    } catch (error) {
      recover(error)
    }
    const host = source?.host ?? options.replaceRegistryHost
    const rule = options.replaceRegistryHost === 'always' ? 'always' : source ? '' : host
    if (!url || typeof rule !== 'string') {
      return url && resolved
    }
    const path = decide('rewrite', projection(url), projection(registry), rule, source && projection(source))
    if (path === false) {
      return resolved
    }
    if (path !== null) {
      url.protocol = registry.protocol
      url.hostname = registry.hostname
      url.port = registry.port
      url.pathname = path
      return url.href
    }
  } catch (error) {
    recover(error)
  }
}

const choose = (name, options) => {
  const scoped = scope => {
    if (typeof scope !== 'string') {
      throw new TypeError('Invalid registry scope')
    }
    return options[decide('key', scope)]
  }
  const { scope } = parse(name)
  return (scope && scoped(scope)) || (options.scope && scoped(options.scope)) ||
    options.registry || 'https://registry.npmjs.org/'
}

const isRegistryResolvedTarball = (node, options) => {
  if (!node.resolved) {
    return false
  }
  const names = getRegistryPackageNames(node)
  if (!names) {
    return false
  }
  try {
    const effective = new URL(registryResolved(node.resolved, options))
    const candidates = Array.from(names, name => projection(new URL(choose(name, options))))
    return decide('allowed', projection(effective), candidates)
  } catch (error) {
    recover(error)
    return false
  }
}

module.exports = { isRegistryResolvedTarball, registryResolved }
