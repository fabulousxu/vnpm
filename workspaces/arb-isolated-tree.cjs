'use strict'

const { join } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { IsolatedNode, IsolatedLink } = require('./arborist/lib/isolated-classes.js')
const { carryRegistryPackageNames } = require('./arborist/lib/registry-package-name.js')
const NodeBins = require('./arb-node-bins.cjs')(process.platform === 'win32')
const key = require('./arb-isolated-key.cjs')
const decide = data => call('arb.isolatedTree', data)
const rules = decide(null)
const store = (id, node) => decide(['store', id, node.packageName])

// Start only with declared bundle edges, then copy the full closure.
// Track directed edges, since distinct parents can share a child.
const bundles = async tree => {
  const stack = []
  const seed = from => {
    for (const [, edge] of from.edgesOut) {
      if (choose(rules.bundle, {
        target: () => edge.to,
        listed: () => (from.package.bundleDependencies || from.package.bundledDependencies || []).includes(edge.to.name),
      })) {
        stack.push({ from, to: edge.to })
      }
    }
  }
  seed(tree)
  for (const child of tree.fsChildren) {
    seed(child)
  }
  const seen = new Set()
  const nodes = new Map()
  const edges = []
  const remember = n => nodes.set(n.location, {
    location: n.location, resolved: n.resolved, name: n.name, optional: n.optional,
    package: { ...n.package, bundleDependencies: undefined },
  })
  while (stack.length) {
    const { from, to } = stack.pop()
    const id = from.location + '=>' + to.location
    if (seen.has(id)) {
      continue
    }
    seen.add(id)
    if (choose(rules.copyParent, { dependency: () => !from.isRoot, ordinary: () => !from.isWorkspace })) {
      remember(from)
    }
    remember(to)
    edges.push([from.isRoot ? rules.root : from.location, to.location])
    to.edgesOut.forEach(edge => {
      if (edge.to) {
        stack.push({ from: edge.from, to: edge.to })
      }
    })
  }
  return { nodes, edges }
}

const workspace = (root, source, state) => {
  const name = source.packageName
  const target = new IsolatedNode({
    location: source.localLocation, name, isOwnerWorkspace: source.isOwnerWorkspace,
    package: source.package, path: source.localPath, resolved: source.resolved, root,
  })
  root.fsChildren.add(target)
  root.inventory.set(target.location, target)
  root.workspaces.set(name, target.path)
  const [relative, hidden] = decide(['member', state.declared.has(name), source.localLocation, name])
  const link = new IsolatedLink({
    location: join(relative), name, package: target.package, parent: root,
    path: join(root.path, relative), realpath: target.path, root, target,
  })
  if (hidden) {
    link.isUndeclaredWorkspaceLink = true
  }
  root.children.set(name, link)
  root.inventory.set(link.location, link)
  target.linksIn.add(link)
}

const child = (root, view, data, location, bundled) => {
  const node = new IsolatedNode({
    isInStore: !bundled, inBundle: bundled, isRegistryDependency: data.isRegistryDependency,
    isRootDependency: data.isRootDependency, location, name: data.packageName || data.name,
    optional: data.optional, package: data.package, parent: root, patched: data.patched,
    path: join(view.localPath, location), resolved: data.resolved, root,
  })
  carryRegistryPackageNames(data, node)
  node.top = { path: view.localPath }
  root.children.set(node.location, node)
  root.inventory.set(node.location, node)
}

const edge = (from, to, name, optional) => {
  const item = { optional, from, to }
  from.edgesOut.set(name, item)
  to.edgesIn.add(item)
}

const connect = (root, { dep, optional, external, from, folder }) => {
  const id = key(dep)
  const address = external && store(id, dep)
  const target = external ? root.children.get(join(address[1])) : root.inventory.get(dep.localLocation)
  if (!target) {
    return
  }
  const bins = Object.assign(new NodeBins(), {
    parent: root, package: dep.package, path: join(dep.root.localPath, folder, dep.name),
  })
  target.binPaths.push(...bins.binPaths)
  const pkg = {
    _id: dep.package._id, bin: target.package.bin, bundleDependencies: undefined, deprecated: undefined,
    scripts: dep.package.scripts, version: dep.package.version,
  }
  const link = new IsolatedLink({
    isStoreLink: true, location: join(folder, dep.name), name: id, optional, parent: root, package: pkg,
    path: join(dep.root.localPath, folder, dep.name), realpath: target.path,
    resolved: external ? address[2] : dep.resolved, root, target,
  })
  link.top = { path: dep.root.localPath }
  edge(from, link, dep.name, optional)
  edge(link, target, dep.name, false)
  root.children.set(link.location, link)
}

function * outgoing (root, state, node, external) {
  const id = key(node)
  if (state.processed.has(id)) {
    return
  }
  state.processed.add(id)
  const owner = choose(rules.owner, { external: () => external, project: () => node.isProjectRoot })
  let from, folder
  if (owner === 'store') {
    const [base, path] = store(id, node)
    from = root.children.get(join(path))
    folder = join(base)
  } else {
    from = owner === 'root' ? root : root.inventory.get(node.localLocation)
    folder = join(node.localLocation, rules.modules)
  }
  if (!from) {
    return
  }
  for (const [field, external, optional] of rules.groups) {
    for (const dep of node[field]) {
      yield { dep, optional, external, from, folder }
    }
  }
}

// Keep the incoming edge pending until all the target's outgoing edges
// have been processed. A back edge still gets connected on return.
const expand = (root, state, node) => {
  const stack = [{ edges: outgoing(root, state, node, false) }]
  while (stack.length) {
    const frame = stack.at(-1)
    const { value, done } = frame.edges.next()
    if (done) {
      stack.pop()
      if (frame.incoming) {
        connect(root, frame.incoming)
      }
    } else {
      stack.push({ edges: outgoing(root, state, value.dep, value.external), incoming: value })
    }
  }
}

module.exports = async (arb, state) => {
  await arb.makeIdealGraph()
  const { nodes, edges } = await bundles(arb.idealTree)
  const view = arb.idealGraph
  const root = new IsolatedNode(view)
  root.root = root
  root.inventory.set('', root)
  for (const item of view.workspaces) {
    workspace(root, item, state)
  }
  const installed = new Set()
  view.external.forEach(item => {
    const id = key(item)
    if (!installed.has(id)) {
      installed.add(id)
      child(root, view, item, join(store(id, item)[1]), false)
    }
  })
  for (const data of nodes.values()) {
    child(root, view, data, data.location, true)
  }
  for (const [parent, name] of edges) {
    const from = parent === rules.root ? root : root.inventory.get(parent)
    const to = root.inventory.get(name)
    edge(from, to, to.name, false)
  }
  expand(root, state, view)
  for (const member of view.workspaces) {
    expand(root, state, member)
  }
  return root
}
