'use strict'

const { homedir } = require('node:os')
const { relative, resolve, sep } = require('node:path')
const { call } = require('../../arb-script-client.cjs')
const choose = require('../../arb-decision.cjs')
const parse = require('../../arb-script-parse.cjs')
const { recover } = require('../../arb-spec.cjs')
const { resolvedSourceSpecs, trustedDisplay, getTrustedRegistryIdentity, isRegistryNode,
  isExactVersionDisjunction } = require('../../arb-script-identity.cjs')

const policy = (...args) => call('arb.scriptPolicy', args)
const rules = call('arb.scriptPolicy', null)

const matchFileOrDir = (node, parsed) => {
  const absolute = parsed.fetchSpec && `file:${parsed.fetchSpec}`
  return resolvedSourceSpecs(node).some(value => choose(rules.local, {
    saved: () => value === parsed.saveSpec, fetched: () => value === parsed.fetchSpec,
    absolute: () => value === absolute,
  }))
}

const matchRegistry = (node, parsed, failClosed) => {
  let known
  if (!choose(rules.candidate, {
    registry: () => isRegistryNode(node), identity: () => (known = getTrustedRegistryIdentity(node)),
    name: () => known.name === parsed.name,
  })) {
    return false
  }
  return policy('registry', parsed.raw, known.version) ?? failClosed
}

const matches = (node, key, failClosed) => {
  let parsed
  try {
    parsed = parse(key, node?.root?.path)
  } catch (error) {
    recover(error)
    return false
  }
  switch (parsed.type) {
    case 'tag':
    case 'range':
    case 'version':
      return matchRegistry(node, parsed, failClosed)
    case 'git':
      return !!node.resolved && node.resolved.startsWith('git') &&
        policy('git', parsed.raw, node.resolved, failClosed === true)
    case 'file':
    case 'directory':
      return matchFileOrDir(node, parsed)
    case 'remote':
      return resolvedSourceSpecs(node).some(value => choose(rules.remote, {
        fetched: () => value === parsed.fetchSpec, saved: () => value === parsed.saveSpec,
      }))
    default:
      return false
  }
}

const isScriptAllowed = (node, policyMap) => {
  if (!choose(rules.eligibility, {
    outside: () => !node.inBundle, present: () => policyMap, object: () => typeof policyMap === 'object',
  })) {
    return null
  }
  const hits = []
  for (const [key, value] of Object.entries(policyMap)) {
    if (matches(node, key, value === false) && typeof value === 'boolean') {
      hits.push(value)
    }
  }
  return policy('verdict', hits)
}

const usable = (key, root) => {
  let parsed
  try {
    parsed = parse(key, root)
  } catch (error) {
    recover(error)
    return false
  }
  if (parsed.type === 'remote' ||
      (parsed.type === 'git' && /^(?:git\+)?(?:https?|ssh|git):/i.test(key))) {
    let url
    try {
      url = new URL(key.replace(/^git\+/i, ''))
    } catch {
      return false
    }
    if (url.username || url.password || url.search || (parsed.type === 'remote' && url.hash)) {
      return false
    }
  }
  return policy('safe', resolve(root || '.'), homedir(), key)
}

const getPolicySourceKey = node => {
  const known = getTrustedRegistryIdentity(node)
  if (known && matches(node, known.name)) {
    return null
  }
  const root = node.root?.path
  const target = node.realpath
  let local = null
  if (typeof root === 'string' && typeof target === 'string') {
    const rel = relative(root, target).split(sep).join('/')
    if (rel) {
      local = 'file:' + (rel.startsWith('.') ? rel : './' + rel)
    }
  }
  const keys = policy('suggest', local, resolvedSourceSpecs(node))
  return keys.find(key => usable(key, root) && matches(node, key)) || null
}

module.exports = Object.assign(isScriptAllowed, {
  isScriptAllowed, matches, isExactVersionDisjunction, getTrustedRegistryIdentity,
  resolvedSourceSpecs, matchFileOrDir, trustedDisplay, getPolicySourceKey,
})
