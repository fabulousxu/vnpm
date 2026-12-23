'use strict'

const fs = require('node:fs')
const { join } = require('node:path')

const write = (dir, fields) => {
  fs.mkdirSync(dir, { recursive: true })
  for (const [name, value] of Object.entries(fields)) {
    const path = join(dir, name)
    if (typeof value === 'string') {
      fs.writeFileSync(path, value)
    } else if (Array.isArray(value)) {
      fs.symlinkSync(value[0], path)
    } else {
      write(path, value)
    }
  }
  return dir
}

// Record all inputs before each invocation, including link text and file
// identity within the tree. Do not follow links or coerce package JSON.
const files = dir => {
  const result = []
  const walk = path => {
    const stat = fs.lstatSync(path)
    result.push([path, stat.mode, stat.nlink, stat.ino, stat.mtimeNs ?? stat.mtimeMs,
      stat.isSymbolicLink() ? fs.readlinkSync(path) : stat.isFile() ? fs.readFileSync(path, 'base64') : null])
    if (stat.isDirectory()) {
      for (const name of fs.readdirSync(path).sort()) {
        walk(join(path, name))
      }
    }
  }
  walk(dir)
  return result
}

// Assign identities before walking the graph. Includes disconnected nodes,
// target aliases and edge back-references which printable trees may omit.
const graph = (tree, Api) => {
  const ids = new Map()
  const id = item => {
    if (item == null) {
      return item
    }
    if (!ids.has(item)) {
      ids.set(item, ids.size)
    }
    return ids.get(item)
  }
  const nodes = [...tree.inventory.values()]
  const order = nodes.map(id)
  const details = nodes.map(n => ({
    node: id(n), class: [n instanceof Api.Node, n instanceof Api.Link],
    name: n.name, path: n.path, location: n.location, realpath: n.realpath, package: n.package,
    symbols: Object.getOwnPropertySymbols(n.package).map(k => [String(k), n.package[k]]),
    resolved: n.resolved, integrity: n.integrity, patched: n.patched,
    extensions: [n.packageExtensionsApplied, n.npmExtensionApplied],
    flags: [n.extraneous, n.dev, n.peer, n.optional, n.devOptional, n.inBundle, n.isWorkspace],
    root: id(n.root), target: id(n.target), parent: id(n.parent), fsParent: id(n.fsParent),
    fsChildren: Array.from(n.fsChildren, id), linksIn: Array.from(n.linksIn, id),
    children: Array.from(n.children, ([key, node]) => [key, id(node)]),
    out: Array.from(n.edgesOut, ([key, edge]) => [key, id(edge), id(edge.from),
      id(edge.to), edge.name, edge.type, edge.rawSpec, edge.spec, edge.error]),
    incoming: Array.from(n.edgesIn, id),
    errors: n.errors.map(e => [e.name, e.message, e.code, e.path]),
    workspaces: n.workspaces && [...n.workspaces],
  }))
  const meta = tree.meta
  return { tree: id(tree), order, details, text: JSON.stringify(tree),
    lock: meta && [meta instanceof Api.Shrinkwrap, meta.filename, meta.loadedFromDisk,
      meta.originalLockfileVersion, meta.ancientLockfile, meta.data] }
}

module.exports = { files, graph, write }
