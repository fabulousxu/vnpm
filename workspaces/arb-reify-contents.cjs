'use strict'

const { readdir, stat } = require('node:fs/promises')
const { resolve, dirname, basename } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { read } = require('./arb-discovery.cjs')
const { normalize } = require('./arb-bin-check.cjs')
const { directoryAt, parent } = require('./arb-reify-path.cjs')
const rules = call('arb.reifyContents', null)
const step = (...args) => call('arb.reifyContents', args)
const declarations = pkg => rules.deps.flatMap(key => Object.keys(pkg[key] || {}))

const absent = error => {
  if (!['ENOENT', 'ENOTDIR', 'EISDIR', 'EACCES', 'EPERM'].includes(error.code)) {
    throw error
  }
}

const manifest = (dir, cache) => {
  if (cache.has(dir)) {
    return cache.get(dir)
  }
  let value
  try {
    const bytes = read(resolve(dir, 'package.json'))
    if (!bytes) {
      return null
    }
    value = JSON.parse(bytes.toString())
  } catch (error) {
    if (!(error instanceof SyntaxError)) {
      absent(error)
    }
    return null
  }
  if (!value || typeof value !== 'object') {
    return null
  }
  normalize(value)
  cache.set(dir, value)
  return value
}

const prepare = pkg => {
  if (choose(rules.alias, { legacy: () => pkg.bundledDependencies, absent: () => !pkg.bundleDependencies })) {
    pkg.bundleDependencies = pkg.bundledDependencies
    delete pkg.bundledDependencies
  }
  const raw = pkg.bundleDependencies
  const tag = choose(rules.normalize, {
    all: () => raw === true, object: () => typeof raw === 'object', notArray: () => !Array.isArray(raw),
  })
  if (tag === 'declarations') {
    pkg.bundleDependencies = declarations(pkg)
  } else if (tag === 'keys') {
    pkg.bundleDependencies = Object.keys(raw)
  }
  return pkg
}

const entries = async path => {
  try {
    return await directoryAt(path, false, dir => readdir(dir, { withFileTypes: true }))
  } catch (error) {
    absent(error)
    return []
  }
}

const modules = async path => {
  const names = []
  const nm = resolve(path, 'node_modules')
  for (const item of await entries(nm)) {
    if (item.name.startsWith('@') && item.isDirectory()) {
      const scoped = await entries(resolve(nm, item.name))
      if (scoped.length) {
        names.push(...scoped.map(pkg => item.name + '/' + pkg.name))
        continue
      }
    }
    names.push(item.name)
  }
  return names
}

// Follow only declarations reachable from the root's bundle list. An
// installed copy inside a child blocks a hoisted copy of the same name.
const bundles = async (root, deps, cache) => {
  const result = []
  const seen = new Set()
  const queue = [{ path: root, deps, parents: [] }]
  for (const current of queue) {
    if (!current.deps.length) {
      continue
    }
    const scopes = [{ path: current.path, names: await modules(current.path) }, ...current.parents]
    const names = [...new Set(current.deps)].filter(key => typeof key === 'string')
    const indices = step('locate', names, scopes.map(scope => scope.names))
    for (const [i, index] of indices.entries()) {
      if (index === null) {
        continue
      }
      const base = scopes[index].path
      const path = resolve(base, 'node_modules', names[i])
      if (seen.has(path)) {
        continue
      }
      seen.add(path)
      if (base === root) {
        result.push(path)
      }
      const pkg = manifest(path, cache)
      if (pkg) {
        queue.push({ path, deps: declarations(pkg), parents: scopes.slice(index) })
      }
    }
  }
  return result
}

const bins = async (dir, pkg, result) => {
  if (!pkg?.bin) {
    return
  }
  const scope = dirname(dir)
  const base = /^@.+/.test(basename(scope)) ? dirname(scope) : scope
  const entries = step('bins', Object.keys(pkg.bin))
  const installed = await Promise.all(entries.map(async name => {
    const path = resolve(base, '.bin', name)
    try {
      await parent(path, false, entry => stat(entry))
      return path
    } catch (error) {
      absent(error)
      return null
    }
  }))
  for (const path of installed) {
    if (path) {
      result.add(path)
    }
  }
}

// The depth-one view consumed by extraction and by reify's moveContents.
// Ordinary dependency directories belong to the caller's tree.
module.exports = async (path, supplied) => {
  path = resolve(path)
  const cache = new Map()
  if (supplied) {
    cache.set(path, supplied)
  }
  const result = new Set()
  const pkg = manifest(path, cache)
  if (pkg) {
    prepare(pkg)
    await bins(path, pkg, result)
  }
  const rows = await entries(path)
  for (const name of step('entries', rows.map(d => [d.name, d.isDirectory()]))) {
    result.add(resolve(path, name))
  }
  if (pkg?.bundleDependencies && rows.some(d => d.name === 'node_modules' && d.isDirectory())) {
    const names = await bundles(path, Array.from(pkg.bundleDependencies), cache)
    // A cached package without bins is ready immediately. Keep the
    // declaration order within each remaining group, independently of
    // the order in which stat calls finish. Unreadable manifests and
    // non-object JSON have no usable bin data.
    const withBins = []
    const unreadable = []
    for (const dir of names) {
      if (!cache.has(dir)) {
        unreadable.push(dir)
        continue
      }
      const child = prepare(cache.get(dir))
      if (child.bin) {
        withBins.push([dir, child])
      } else {
        result.add(dir)
      }
    }
    for (const [dir, child] of withBins) {
      await bins(dir, child, result)
      result.add(dir)
    }
    for (const dir of unreadable) {
      result.add(dir)
    }
  }
  return [...result]
}
