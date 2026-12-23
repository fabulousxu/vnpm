'use strict'

const { basename, dirname } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { parse } = require('./arb-spec.cjs')
const consistentResolve = require('./arborist/lib/consistent-resolve.js')
const versionFromTgz = require('./arborist/lib/version-from-tgz.js')
const { overrideResolves } = require('./arborist/lib/override-resolves.js')
const relpath = require('./arborist/lib/relpath.js')

const rules = call('arb.lockMeta', null)
const decide = (...args) => call('arb.lockMeta', args)
const folderName = dir => dir ? decide('folder', basename(dirname(dir)), basename(dir)) : false

const fieldValue = (pkg, key) => {
  const value = pkg[key]
  const op = choose(rules.mode, {
    truthy: () => value,
    license: () => key === 'license' && typeof value === 'object' && value.type,
    empty: () => typeof value === 'object' && !Object.keys(value).length,
  })
  if (op === 'type') {
    return value.type
  }
  return op === 'copy' ? value : null
}

const copyPackage = (pkg, output) => {
  for (const [key, name] of rules.package) {
    const value = fieldValue(pkg(), key)
    if (value) {
      output[name] = value
    }
  }
}

const metadata = (node, path, options = {}) => {
  if (node.isLink) {
    return { resolved: relpath(path, node.realpath), link: true }
  }
  const meta = {}
  copyPackage(() => node.package, meta)
  const name = node.packageName
  if (choose(rules.name, {
    named: () => name, root: () => node === node.root,
    alias: () => name !== node.name, differentFolder: () => folderName(node.realpath) !== name,
  })) {
    meta.name = name
  }
  if (node.isTop && node.package.devDependencies) {
    meta.devDependencies = node.package.devDependencies
  }
  for (const key of rules.node) {
    if (node[key]) {
      meta[key] = node[key]
    }
  }
  const resolved = consistentResolve(node.resolved, node.path, path, true)
  const action = choose(rules.resolved, {
    known: () => resolved, registry: () => node.isRegistryDependency,
  })
  if (action !== 'skip') {
    meta.resolved = action === 'option' ? overrideResolves(resolved, options) : resolved
  }
  if (node.extraneous) {
    meta[rules.extra[0]] = true
  } else {
    const read = {
      dev: () => node.dev, optional: () => node.optional, devOptional: () => node.devOptional,
    }
    for (const key of rules.ordinary) {
      if (key === 'devOptional' ? choose(rules.mixed, read) : node[key]) {
        meta[key] = true
      }
    }
  }
  return meta
}

const checkYarnLock = (state, input, options = {}) => {
  const spec = parse(input)
  const { yarnLock, loadedFromDisk } = state
  const hit = yarnLock && !loadedFromDisk && yarnLock.entries.get(spec.raw)
  if (hit && hit.version) {
    const { resolved, version, integrity } = hit
    const [registry, normalized] = decide('source', !!spec.registry, String(resolved))
    const archive = registry && versionFromTgz(spec.name, resolved)
    const pinned = archive?.name && archive.version
      ? decide('pin', spec.name || '', typeof version === 'string' ? version : '', resolved,
        [archive.name, archive.version])
      : resolved
    if (pinned) {
      options.resolved = typeof resolved === 'string' ? normalized :
        resolved.replace(/^https?:\/\/registry\.yarnpkg\.com\//, 'https://registry.npmjs.org/')
      options.integrity = integrity
      return parse(`${spec.name}@${pinned}`)
    }
  }
  return spec
}

module.exports = { metadata, copyPackage, fieldValue, folderName, checkYarnLock }
