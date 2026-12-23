'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { avoid } = require('./arb-ideal-report.cjs')
const { releaseAge } = require('./arb-ideal-add.cjs')
const step = args => call('arb.idealManifest', args)
const rules = step(null)
const sources = new Map(rules.sources)
const root = edge => choose(rules.owner, {
  project: () => edge?.from?.isProjectRoot, workspace: () => edge?.from?.isWorkspace,
})

const check = (arb, spec, edge) => {
  const kind = spec.type
  const key = sources.get(kind)
  if (!key) {
    return
  }
  const setting = arb.options[key] ?? 'all'
  if (setting === 'all') {
    return
  }
  const policy = typeof setting === 'string' ? setting : ''
  const denial = step(['policy', kind, policy, root(edge)])
  if (denial) {
    const [code, message] = denial
    throw Object.assign(new Error(message), { code, package: spec.toString() })
  }
}

// Check the requesting edge before any cache access. Consult the lock
// before choosing the key, and publish only completed manifest reads.
const fetch = async (arb, state, spec, edge) => {
  check(arb, spec, edge)
  const options = {
    ...arb.options, avoid: avoid(arb, spec.name), fullMetadata: true,
    before: releaseAge(arb, spec), _isRoot: root(edge),
  }
  const requested = spec
  spec = arb.idealTree.meta.checkYarnLock(spec, options)
  if (choose(rules.reuse, { known: () => state.manifests.has(spec.raw) }) === 'reuse') {
    return state.manifests.get(spec.raw)
  }
  process.emit('log', 'silly', 'fetch manifest',
    spec.raw.replace(spec.rawSpec, step(['display', spec.rawSpec])))
  const pkg = await state.manifest(spec, options, !!requested.registry)
  state.manifests.set(spec.raw, pkg)
  return pkg
}

module.exports = { check, fetch }
