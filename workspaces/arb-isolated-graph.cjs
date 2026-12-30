'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { folderName } = require('./arb-lock-meta.cjs')
const { carryRegistryPackageNames } = require('./arborist/lib/registry-package-name.js')
const rules = call('arb.isolatedGraph', null)
const create = () => ({
  locals: new Map(), externals: new Map(), omitted: new Set(), declared: new Set(), processed: new Set(),
})

const owner = node => ({
  root: () => node?.isProjectRoot, workspace: () => node?.isWorkspace,
})
// An edge may expose a live getter. Resolve the object separately for
// each question, including the target read after the filter succeeds.
const file = read => choose(rules.file, {
  link: () => read()?.isLink, file: () => read().resolved?.startsWith('file:'),
})
const peer = (node, other) => ({
  found: () => other, other: () => other !== node, active: () => !other.inert,
})

// Reserve the output object before the recursive calls. Links, workspaces
// and optional dependencies can encounter an unfinished object in a cycle.
const workspace = async (arb, state, node) => {
  if (state.locals.has(node)) {
    return state.locals.get(node)
  }
  const out = {}
  state.locals.set(node, out)
  out.localLocation = node.location
  out.localPath = node.path
  out.isWorkspace = true
  out.isOwnerWorkspace = node.isWorkspace
  out.resolved = node.resolved
  await assign(arb, state, node, out)
  return out
}

const external = async (arb, state, node) => {
  if (state.externals.has(node)) {
    return state.externals.get(node)
  }
  const out = {}
  state.externals.set(node, out)
  await assign(arb, state, node, out)
  out.optional = node.optional
  out.resolved = node.resolved
  out.version = node.version
  out.isRegistryDependency = node.isRegistryDependency
  carryRegistryPackageNames(node, out)
  out.isRootDependency = [...node.edgesIn].some(edge => choose(rules.rootDep, {
    valid: () => edge.valid, root: () => edge.from?.isProjectRoot, workspace: () => edge.from?.isWorkspace,
  }))
  return out
}

const dependencies = (node, state) => {
  let edges = [...node.edgesOut.values()].filter(edge => choose(rules.dependency, {
    target: () => edge.to?.target,
    unbundled: () => !(node.package.bundledDependencies || node.package.bundleDependencies)?.includes(edge.to.name),
  }))
  const { omitted } = state
  if (choose(rules.owners, owner(node)) && omitted.size) {
    edges = edges.filter(edge => !choose(rules.omit, {
      dev: () => edge.dev, noDev: () => omitted.has('dev'),
      optional: () => edge.optional, noOptional: () => omitted.has('optional'),
      peer: () => edge.peer, noPeer: () => omitted.has('peer'),
    }))
  }

  let required = edges.filter(edge => !edge.optional).map(edge => edge.to.target)
  if (node.isProjectRoot) {
    required = required.filter(n => choose(rules.direct, {
      ordinary: () => !n.isWorkspace, declared: () => state.declared.has(n.packageName),
    }))
  }
  const peers = node.package.peerDependencies
  if (peers && node.legacyPeerDeps) {
    const names = new Set(edges.map(edge => edge.name))
    for (const name in peers) {
      if (!names.has(name)) {
        const other = node.resolve(name)
        if (choose(rules.legacy, peer(node, other))) {
          required.push(other.target)
        }
      }
    }
  }
  const targets = new Set(edges.filter(edge => file(() => edge.to)).map(edge => edge.to.target))
  const local = n => choose(rules.location, {
    workspace: () => n.isWorkspace, child: () => node.fsChildren?.has(n), file: () => targets.has(n),
  })
  const optional = edges.filter(edge => edge.optional).map(edge => edge.to.target)
  const metadata = node.package.peerDependenciesMeta
  if (metadata) {
    const known = new Set([...required, ...optional].map(n => n.name))
    for (const name in metadata) {
      if (choose(rules.missing, { optional: () => metadata[name]?.optional, unseen: () => !known.has(name) })) {
        const other = node.resolve(name)?.target
        if (choose(rules.meta, { ...peer(node, other), external: () => !local(other) })) {
          optional.push(other)
        }
      }
    }
  }
  return { required, local, optional }
}

const assign = async (arb, state, node, out) => {
  out.root = arb.idealGraph
  out.id = arb.counter++
  out.name = out.isWorkspace ? (node.packageName || node.name) : node.name
  out.packageName = folderName(node.packageName || node.path)
  out.patched = node.patched
  out.package = { ...node.package }
  out.package.bundleDependencies = undefined
  const { required, local, optional } = dependencies(node, state)
  // Await each group before allocating IDs for the next. The order used
  // for storage keys is different from the creation order.
  const inputs = { required, optional }
  const proxies = { workspace, external }
  for (const [field, list, proxy, select] of rules.allocate) {
    const targets = inputs[list].filter(n => choose(select, {
      near: () => local(n), active: () => !n.inert,
    }))
    out[field] = await Promise.all(targets.map(n => proxies[proxy](arb, state, n)))
  }
  out.dependencies = rules.groups.flatMap(key => out[key])
}

const collect = async (arb, state) => {
  const root = arb.idealTree
  const omitted = state.omitted = new Set(arb.options.omit)
  const pkg = root.package
  const declarations = rules.declarations.map(([field, kind]) => (!kind || !omitted.has(kind)) && pkg[field])
  state.declared = new Set(Object.keys(Object.assign({}, ...declarations)))
  arb.idealGraph = {
    external: [], isProjectRoot: true, localLocation: root.location, localPath: root.path, path: root.path,
  }
  arb.counter = 0
  const children = [...root.fsChildren.values()].filter(n => !n.extraneous)
  arb.idealGraph.workspaces = await Promise.all(children.map(n => workspace(arb, state, n)))
  const visited = new Set()
  const stack = [root, ...root.fsChildren]
  while (stack.length) {
    const node = stack.pop()
    if (visited.has(node.location)) {
      continue
    }
    visited.add(node.location)
    node.edgesOut.forEach(edge => {
      if (choose(rules.traverse, {
        present: () => edge.to,
        unbundled: () => !(node.package.bundleDependencies || node.package.bundledDependencies || []).includes(edge.to.name),
        keep: () => !edge.to.shouldOmit?.(omitted),
      })) {
        stack.push(edge.to)
      }
    })
    const target = choose(rules.discover, {
      local: () => file(() => node), outside: () => !root.fsChildren.has(node),
      targetOutside: () => !root.fsChildren.has(node.target), dependency: () => !node.isProjectRoot,
      ordinary: () => !node.isWorkspace, active: () => !node.inert,
    })
    if (target === 'local') {
      arb.idealGraph.workspaces.push(await workspace(arb, state, node.target))
    } else if (target === 'external') {
      arb.idealGraph.external.push(await external(arb, state, node))
    }
  }
  await assign(arb, state, root, arb.idealGraph)
}

module.exports = { create, collect }
