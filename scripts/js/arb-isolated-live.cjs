'use strict'

const { resolve } = require('node:path')
const { old } = require('./arb-live.cjs')
const { shape } = require('./api-live.cjs')
const source = old('@npmcli/arborist/lib/arborist/isolated-reifier.js')(class {})
const oldNames = old('@npmcli/arborist/lib/registry-package-name.js')
const nativeNames = require('../../workspaces/arborist/lib/registry-package-name.js')

// Allocate IDs by object identity, not location. Aliases and cached proxies
// from a prior graph remain visible even if two locations are identical.
const record = (arb, original, ids = new Map()) => {
  const names = original ? oldNames : nativeNames
  const pending = []
  const queued = new Set()
  const id = obj => {
    if (!ids.has(obj)) {
      ids.set(obj, ids.size)
    }
    if (!queued.has(obj)) {
      queued.add(obj)
      pending.push(obj)
    }
    return ids.get(obj)
  }
  const nodes = []
  const root = id(arb.idealGraph)
  for (const node of pending) {
    const { root, external, workspaces, dependencies, localDependencies, externalDependencies,
      externalOptionalDependencies, ...rest } = node
    const selection = names.getRegistryPackageNames(node)
    nodes.push([id(node), Object.keys(node), root && id(root), shape(rest),
      selection && [...selection], ...[external, workspaces, dependencies, localDependencies,
        externalDependencies, externalOptionalDependencies].map(list => list?.map(id))])
  }
  return [root, arb.counter, nodes]
}

const sample = (trace, mask, mode = {}) => {
  const base = resolve('project')
  const make = (name, fields = {}) => {
    const location = 'node_modules/' + name
    const path = resolve(base, location)
    const pkg = { name, version: '1.2.0', _id: name + '@1.2.0', scripts: { install: 'printf local' } }
    const node = { name, packageName: name, package: pkg, location, path, version: pkg.version,
      fsChildren: new Set(), edgesIn: new Set(), edgesOut: new Map(), resolved: 'file:' + name,
      resolve (key) {
        trace.push(['resolve', name, key])
        return lookup.get(key)
      },
      shouldOmit (keys) {
        trace.push(['omit', name, [...keys]])
        return keys.has(this.kind)
      },
      ...fields }
    node.target = node
    return node
  }
  const root = make('app', { location: '', path: base, isRoot: true, isProjectRoot: true })
  const ws = make('workspace', { location: 'lib/ws', path: resolve(base, 'lib/ws'), isWorkspace: true })
  const remote = make('elsewhere', { location: 'lib/file', path: resolve(base, 'lib/file') })
  const a = make('alias', { packageName: '@group/a', isRegistryDependency: true, kind: 'dev' })
  const b = make('b', { optional: true, kind: 'optional' })
  const c = make('c', { kind: 'peer' })
  const d = make('d')
  const lookup = new Map([root, ws, remote, a, b, c, d].map(n => [n.name, n]))
  const connect = (from, to, extra = {}) => {
    const name = to ? to.name : 'absent'
    const edge = { name, from, to, spec: '1', rawSpec: '1', valid: true, ...extra }
    from.edgesOut.set(name, edge)
    to?.edgesIn.add(edge)
    return edge
  }
  const link = to => make(to.name, { isLink: true, isWorkspace: to.isWorkspace })
  const w = link(ws)
  w.target = ws
  const f = link(remote)
  f.target = remote
  root.fsChildren.add(ws)
  if (mask & 1) {
    root.fsChildren.add(remote)
  }
  if (mask & 2) {
    root.package[mode.section || 'dependencies'] = { workspace: '1' }
  }
  root.package.optionalDependencies = { ...root.package.optionalDependencies, b: '1' }
  connect(root, w)
  connect(root, f)
  connect(root, mode.missing ? null : a, { dev: true, valid: !mode.invalid })
  connect(root, b, { optional: true })
  connect(root, c, { peer: true, optional: !!mode.peerOptional })
  connect(ws, a, { peer: true })
  connect(ws, remote)
  connect(a, b, { optional: true })
  connect(b, c, { peer: true })
  connect(c, d)
  if (mask & 4) {
    connect(d, a)
    connect(remote, w)
    connect(a, a)
  }
  if (mask & 8) {
    c.inert = true
    b.patched = { integrity: 'local-content' }
  }
  if (mask & 16) {
    root.package[mode.bundles || 'bundleDependencies'] = ['b']
    ws.package.bundleDependencies = ['alias']
    d.extraneous = true
    root.fsChildren.add(d)
  }
  if (mask & 32) {
    d.legacyPeerDeps = true
    d.package.peerDependencies = { alias: '1', d: '*', b: '1', absent: '*', c: '1' }
    b.package.peerDependenciesMeta = Object.fromEntries(
      ['alias', 'd', 'b', 'absent', 'workspace', 'c'].map(key => [key, { optional: true }]))
    b.package.peerDependenciesMeta.disabled = { optional: false }
  }
  if (mode.unset) {
    delete ws.packageName
    delete c.shouldOmit
    delete a.fsChildren
    delete w.resolved
  }
  if (mode.fail) {
    c.shouldOmit = () => { throw new Error('omit observation') }
  }
  return root
}

module.exports = { record, sample, source }
