'use strict'

const { resolve } = require('node:path')
const { call } = require('./arb-script-client.cjs')
const choose = require('./arb-decision.cjs')
const versionFromTgz = require('./arborist/lib/version-from-tgz.js')
const spec = require('./arb-spec.cjs')
const rules = call('arb.scriptIdentity', null)

const text = value => typeof value === 'string'
const stored = node => {
  if (node?.isInStore) {
    return true
  }
  const paths = [node?.path, node?.realpath].filter(text)
  const roots = [node?.root?.path, node?.root?.realpath].filter(text).map(root => resolve(root))
  return call('arb.scriptIdentity', ['store', roots, paths])
}

const resolvedSourceSpecs = node => {
  const values = new Set()
  const insert = value => {
    if (choose(rules.insert, { text: () => text(value), present: () => value !== '', fresh: () => !values.has(value) })) {
      values.add(value)
    }
  }
  insert(node?.resolved)
  if (choose(rules.fallback, {
    absent: () => !node?.resolved, outside: () => !stored(node), links: () => node?.linksIn,
    iterable: () => typeof node.linksIn[Symbol.iterator] === 'function',
  })) {
    let seen = false
    for (const link of node.linksIn) {
      seen = true
      insert(link.resolved)
    }
    if (seen) {
      insert(node.realpath)
      insert(node.path)
    }
  }
  return [...values]
}

const edgeName = edges => {
  if (!edges || typeof edges[Symbol.iterator] !== 'function') {
    return null
  }
  for (const edge of edges) {
    let parsed
    try {
      parsed = spec.resolve(edge.name, edge.spec)
    } catch (error) {
      spec.recover(error)
      continue
    }
    const path = choose(rules.identity, {
      alias: () => parsed.type === 'alias', target: () => parsed.subSpec,
      targetRegistry: () => parsed.subSpec.registry, registry: () => parsed.registry,
    })
    if (path === 'alias') {
      return parsed.subSpec.name
    }
    if (path === 'direct') {
      return parsed.name
    }
  }
  return null
}

const inbound = node => {
  const direct = edgeName(node?.edgesIn)
  if (!choose(rules.delegate, {
    unknown: () => !direct, store: () => stored(node), empty: () => node.edgesIn?.size === 0,
  })) {
    return direct
  }
  let name = null
  if (node.linksIn && typeof node.linksIn[Symbol.iterator] === 'function') {
    for (const link of node.linksIn) {
      let next
      if (!choose(rules.consensus, {
        registry: () => link.isRegistryDependency, named: () => (next = edgeName(link.edgesIn)),
        agrees: () => !name || name === next,
      })) {
        return null
      }
      name = next
    }
  }
  return name
}

const getTrustedRegistryIdentity = node => {
  if (node.resolved && text(node.resolved)) {
    const parsed = versionFromTgz('', node.resolved)
    if (parsed?.name && parsed.version) {
      return parsed
    }
  }
  const name = inbound(node)
  return name ? { name, version: null } : null
}

const trustedDisplay = node => {
  const trusted = getTrustedRegistryIdentity(node)
  return { name: trusted?.name || node.name || null, version: trusted?.version || node.version || null }
}

const isRegistryNode = node => choose(rules.registry, {
  explicit: () => typeof node.isRegistryDependency === 'boolean', positive: () => node.isRegistryDependency,
  store: () => stored(node), empty: () => node.edgesIn?.size === 0, links: () => node.linksIn?.size > 0,
  all: () => [...node.linksIn].every(link => link.isRegistryDependency),
  missing: () => !node.resolved, version: () => !!node.version,
  archive: () => call('arb.scriptIdentity', ['archive', `${node.resolved}`]),
})

const isExactVersionDisjunction = value =>
  text(value) && call('arb.scriptIdentity', ['exact', value])

module.exports = { getTrustedRegistryIdentity, trustedDisplay, resolvedSourceSpecs, isRegistryNode,
  isExactVersionDisjunction }
