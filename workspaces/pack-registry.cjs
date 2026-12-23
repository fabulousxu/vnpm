'use strict'

const { call, problem } = require('./bridge.cjs')
const { request, read } = require('./packument.cjs')
const { pick } = require('./pack-pick.cjs')
const { merge } = require('./pack-claims.cjs')
const trust = require('./pack-trust.cjs')
const remote = require('./pack-remote.cjs')
const download = require('./pack-download.cjs')

// The picker may return a shallow copy. The dist reference survives the
// copy. Use it to recover all version keys before serializing the object.
const versions = (doc, picked) => {
  const keys = []
  for (const table of [doc.versions, doc.stagedVersions?.versions, doc.policyRestrictions?.versions]) {
    for (const [key, value] of Object.entries(table || {})) {
      if (value?.dist === picked.dist) {
        keys.push(key)
      }
    }
  }
  return keys
}

const apply = (pkg, changes) => {
  for (const [op, key, value] of changes) {
    if (op === 'drop') {
      delete pkg[key][value]
    } else if (op === 'erase') {
      delete pkg[key]
    } else if (op === 'set') {
      pkg[key] = value
    } else if (op === 'copy') {
      pkg[key] = pkg[value]
    } else if (op !== 'keep') {
      throw problem('EAPIPROTOCOL', 'Unknown manifest operation')
    }
  }
}

const inspect = async (entry, doc, opts, registry) =>
  inspectPicked(entry, doc, opts, registry, await pick(doc, entry.rawSpec.trim(), opts))

const archivePlan = fields => call('pack.registry', fields)

const inspectPicked = async (entry, doc, opts, registry, pkg, plan = archivePlan) => {
  const fields = [entry.name, entry.rawSpec, doc.time, pkg, versions(doc, pkg)]
  const dist = pkg.dist
  const advertised = { integrity: dist?.integrity, shasum: dist?.shasum }
  const [resolved, changes] = await plan(fields)
  apply(pkg, changes)
  const { claim, input } = await merge(advertised, opts)
  if (claim) {
    pkg._integrity = claim
  }
  if (opts.verifySignatures) {
    await trust.verify(registry, pkg, doc.time?.[pkg.version], input, opts)
  }
  if (claim && dist.signatures) {
    pkg._signatures = dist.signatures
  }
  if (dist.attestations && opts.verifyAttestations) {
    const bundles = await trust.attest(registry, pkg, entry.rawSpec, input, opts)
    pkg._attestations = dist.attestations
    pkg._attestationBundles = bundles
  } else if (claim && dist.attestations) {
    pkg._attestations = dist.attestations
  }
  return { pkg, claim, input, resolved }
}

const manifest = async (entry, opts) => {
  const ticket = await request(entry, opts, !!opts.verifySignatures)
  const doc = await read(ticket, opts)
  const result = await inspect(entry, doc, opts, ticket.registry)
  return { ...result, registry: ticket.plan.base }
}

const build = async (entry, opts) => {
  const info = await manifest(entry, opts)
  // Do not let later mutations of a caller's packument cache select the
  // output file name. Only pass fields used by the destination policy.
  const pkg = { name: info.pkg.name, version: info.pkg.version }
  return download.finish(entry, opts, { ...info, pkg },
    (target, options) => remote.fetch(target, options, info.registry))
}

module.exports = { inspect, inspectPicked, apply, manifest, build }
