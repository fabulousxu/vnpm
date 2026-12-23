'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { log } = require('./log.cjs')
const { isReleaseAgeExcluded } = require('./arborist/lib/release-age-exclude.js')
const decide = (...args) => call('arb.queryUpdates', args)
const rules = call('arb.queryUpdates', null)
const compare = (op, version, current) =>
  decide(op, version, typeof current, typeof current === 'string' ? current : '')

const fetchVersions = async (read, name, options) => {
  let doc
  try {
    doc = await read(name, { ...options, fullMetadata: false })
  } catch (error) {
    log.warn('query', `could not retrieve packument for ${name}: ${error.message}`)
    return []
  }
  const versions = decide('versions', Object.keys(doc.versions))
  if (!choose(rules.limited, {
    time: () => doc.time, before: () => options.before,
    ordinary: () => !isReleaseAgeExcluded(name, options.minReleaseAgeExclude),
  })) {
    return versions
  }
  return versions.filter(v => choose(rules.released, {
    published: () => doc.time[v], within: () => Date.parse(doc.time[v]) <= options.before,
  }))
}

const record = (node, key, greater) => {
  const hits = []
  for (const edge of node.edgesIn) {
    const versions = greater.filter(v => {
      const spec = edge.spec
      return decide('edge', v, typeof spec === 'string' ? spec : null, key === 'inRange')
    })
    if (versions.length) {
      hits.push({ from: edge.from.location, versions })
    }
  }
  if (!hits.length) {
    return false
  }
  node.queryContext.outdated = { ...node.queryContext.outdated, [key]: hits }
  return node
}

module.exports = read => ({ options }) => {
  // Promise and version array identity are local to a selector evaluation.
  const cache = new Map()
  const outdated = async (items, kind) => {
    const mode = decide('mode', kind)
    const matches = await Promise.all(items.map(async node => {
      if (!choose(rules.candidate, {
        dependency: () => !node.isProjectRoot, public: () => !node.package.private,
      })) {
        return false
      }
      if (!cache.has(node.name)) {
        cache.set(node.name, fetchVersions(read, node.name, options))
      }
      const versions = await cache.get(node.name)
      node.queryContext.versions = versions
      const greater = versions.filter(v => compare('greater', v, node.version))
      if (!greater.length || mode === 'none') {
        return false
      }
      if (mode === 'diff') {
        // filter reads the entire list, including accessors after the first hit.
        return greater.filter(v => compare('change', v, node.version) === kind).length ? node : false
      }
      return mode === 'any' ? node : record(node, mode, greater)
    }))
    return matches.filter(Boolean)
  }
  return { outdated }
}
