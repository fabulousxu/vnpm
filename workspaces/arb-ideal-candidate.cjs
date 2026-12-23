'use strict'

const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { resolve: parse } = require('./arb-spec.cjs')
const { normalize } = require('./arb-manifest.cjs')
const { check, fetch } = require('./arb-ideal-manifest.cjs')
const { apply } = require('./arb-ideal-extensions.cjs')
const Node = require('./arborist/lib/node.js')
const Link = require('./arborist/lib/link.js')
const step = args => call('arb.idealCandidate', args)
const rules = step(null)

const checkTransport = error => {
  if (String(error?.code).startsWith('EAPI')) {
    throw error
  }
}

const failure = (arb, state, name, parent, error, edge) => {
  checkTransport(error)
  error.requiredBy = edge?.from?.location || rules.root
  const node = new Node({ name, parent, error, installLinks: arb.installLinks, legacyPeerDeps: arb.legacyPeerDeps })
  state.loadFailures.add(node)
  return node
}

module.exports = async (arb, state, name, spec, parent, edge) => {
  try {
    check(arb, spec, edge)
  } catch (error) {
    return failure(arb, state, name, parent, error, edge)
  }
  const { installLinks, legacyPeerDeps } = arb
  const workspace = arb.idealTree.workspaces && arb.idealTree.workspaces.has(spec.name)
  let internal = false
  if (choose(rules.relative, {
    parent: () => edge?.rawSpec.startsWith(rules.parent),
    current: () => edge?.rawSpec.startsWith(rules.current),
  })) {
    const base = resolve(parent.realpath)
    const raw = edge.rawSpec
    internal = step(['internal', resolve(arb.idealTree.realpath), base, raw])
  }
  const installed = choose(rules.installed, {
    present: () => parent, plain: () => !parent.isLink, file: () => parent.resolved?.startsWith(rules.file),
  })
  const transitive = choose(rules.transitive, {
    directory: () => spec.type === 'directory', installed: () => installed, copy: () => installLinks,
  })
  if (choose(rules.link, {
    directory: () => spec.type === 'directory', direct: () => !transitive,
    workspace: () => workspace, internal: () => internal, noCopy: () => !installLinks,
  })) {
    const realpath = spec.fetchSpec
    const { content: pkg } = await normalize(realpath).catch(error => {
      checkTransport(error)
      return { content: {} }
    })
    const link = new Link({ name, parent, realpath, pkg, installLinks, legacyPeerDeps })
    state.linkNodes.add(link)
    return link
  }
  if (workspace) {
    const existing = arb.idealTree.edgesOut.get(spec.name).to
    if (choose(rules.reuse, {
      found: () => existing, workspace: () => existing.isWorkspace, satisfied: () => existing.satisfies(edge),
    })) {
      return existing
    }
  }
  if (transitive && edge) {
    const origin = resolve(parent.resolved.slice(rules.file.length))
    spec = parse(name, step(['rebase', origin, edge.rawSpec]))
  }
  return fetch(arb, state, spec, edge).then(pkg => {
    if (choose(rules.incomplete, { missing: () => !pkg.version, registry: () => spec.registry })) {
      const [code, message] = step(['missing', `${name}`])
      return failure(arb, state, name, parent, Object.assign(new Error(message), { code }), edge)
    }
    const data = apply(state, pkg)
    const node = new Node({ name, parent, pkg: data.pkg, installLinks, legacyPeerDeps })
    if (data.npmExtensionApplied) {
      node.npmExtensionApplied = data.npmExtensionApplied
    }
    if (data.packageExtensionsApplied) {
      node.packageExtensionsApplied = data.packageExtensionsApplied
    }
    return node
  }, error => failure(arb, state, name, parent, error, edge))
}
