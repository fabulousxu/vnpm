'use strict'

const { resolve } = require('node:path')
const { call } = require('../../arb-client.cjs')
const { parse } = require('../../arb-spec.cjs')
const { patchIntegrity } = require('../../arb-hash.cjs')
const { read } = require('../../arb-discovery.cjs')
const { log } = require('../../log.cjs')

const decide = (...args) => call('arb.patches', args)
const text = value => typeof value === 'string' ? value : ''
const parseSelector = key => {
  if (typeof key !== 'string') {
    throw new TypeError('key.indexOf is not a function')
  }
  return decide('parse', key)
}

const matchSelector = (selectors, node) => {
  const { name, version } = node
  const matches = selectors.filter(s => s.name === name)
  const valid = spec => decide('valid', text(spec))
  const exact = matches.find(s => s.spec && valid(s.spec) &&
    decide('exact', text(s.spec), typeof version, text(version)))
  if (exact) {
    return exact
  }
  const candidates = []
  const ranges = []
  for (const s of matches) {
    if (s.spec && !valid(s.spec)) {
      candidates.push(s)
      ranges.push(text(s.spec))
    }
  }
  if (ranges.length) {
    const index = decide('choose', String(name), text(version), ranges)
    if (index !== null) {
      return candidates[index]
    }
  }
  return matches.find(s => s.spec === null) || null
}

const readPatch = async (cache, root, file) => {
  if (!cache.has(file)) {
    // Let the host reject invalid path argument types before serialization.
    resolve(root, file)
    const absolute = decide('path', resolve(root), file)
    let bytes
    try {
      bytes = read(absolute)
    } catch (error) {
      if (error.code === 'EUNSAFEFILE') {
        return decide('unsafe', file)
      }
      if (['EACCES', 'EISDIR', 'EPERM'].includes(error.code)) {
        return decide('missing', file)
      }
      throw error
    }
    if (bytes === null) {
      return decide('missing', file)
    }
    cache.set(file, patchIntegrity(bytes))
  }
  return cache.get(file)
}

const finish = (tree, selectors, used, rm, allow) => {
  const rows = selectors.filter(s => !used.has(s.key)).map(s => [s.key, String(s.patchPath)])
  const removed = [...new Set(rm)].filter(value => typeof value === 'string')
  const notices = decide('notices', rows, removed)
  if (notices.length) {
    const result = { ...tree.package.patchedDependencies }
    for (const [key, message] of notices) {
      delete result[key]
      log.notice('patch', message)
    }
    tree.package.patchedDependencies = Object.keys(result).length ? result : undefined
  }
  decide('unused', rows, removed, !!allow)
}

const resolvePatchedDependencies = async (tree, { path, allowUnusedPatches, rm }) => {
  const selectors = Object.entries(tree.package?.patchedDependencies || {})
    .map(([key, patchPath]) => ({ ...parseSelector(key), key, patchPath }))
  const cache = new Map()
  const used = new Set()
  for (const node of tree.inventory.values()) {
    if (node.isWorkspace) {
      const pkg = node.package
      if (pkg?.patchedDependencies && Object.keys(pkg.patchedDependencies).length) {
        decide('workspace', String(node.name))
      }
    } else if (!node.isProjectRoot) {
      const rule = matchSelector(selectors, node)
      if (!rule) {
        if (node.patched) {
          node.patchRemoved = true
        }
        node.patched = null
      } else {
        if ([...node.edgesIn].some(edge => edge.spec && !parse(edge.spec).registry)) {
          decide('target', String(node.name), String(node.version), rule.key)
        }
        const integrity = await readPatch(cache, path, rule.patchPath)
        node.patched = { path: rule.patchPath, integrity }
        used.add(rule.key)
      }
    }
  }
  if (selectors.length) {
    finish(tree, selectors, used, rm, allowUnusedPatches)
  }
}

module.exports = { resolvePatchedDependencies, matchSelector, parseSelector }
