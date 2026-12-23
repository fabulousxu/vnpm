'use strict'

const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { copyPackage } = require('./arb-lock-meta.cjs')
const specFromLock = require('./arborist/lib/spec-from-lock.js')
const consistentResolve = require('./arborist/lib/consistent-resolve.js')
const versionFromTgz = require('./arborist/lib/version-from-tgz.js')
const relpath = require('./arborist/lib/relpath.js')
const decide = (...args) => call('arb.legacyLock', args)
const rules = call('arb.legacyLock', null)

const fromRecord = (state, loc, name, lock) => {
  if (!lock) {
    return {}
  }
  const spec = specFromLock(name, lock, state.path)
  const packages = state.data.packages
  if (spec.type === 'directory') {
    const target = relpath(state.path, spec.fetchSpec)
    packages[loc] = { link: true, resolved: target }
    if (!packages[target]) {
      fromRecord(state, target, name, { ...lock, version: null })
    }
    return packages[loc]
  }

  const meta = {}
  if (lock.requires && typeof lock.requires === 'object') {
    meta.requires = lock.requires
  }
  for (const key of rules.flags) {
    if (lock[key]) {
      meta[key] = true
    }
  }
  if (loc === '') {
    meta.name = lock.name
  }
  if (lock.integrity) {
    meta.integrity = lock.integrity
  }
  const read = {
    version: () => lock.version,
    integrity: () => lock.integrity,
    resolved: () => lock.resolved,
    registry: () => spec.registry,
    known: () => spec.type,
    fetch: () => spec.fetchSpec,
    git: () => spec.type === 'git',
    file: () => spec.type === 'file',
    remote: () => spec.type === 'remote',
    alias: () => spec.type === 'alias',
    exact: () => spec.type === 'version',
    hasVersion: () => meta.version,
  }
  const version = choose(rules.version, read)
  if (version === 'git') {
    meta.resolved = consistentResolve(spec, state.path, state.path)
    packages[loc] = meta
    return meta
  }
  if (version === 'copy') {
    meta.version = lock.version
  }
  const source = choose(rules.resolved, read)
  if (source === 'copy') {
    meta.resolved = lock.resolved
  } else if (source === 'file') {
    meta.resolved = consistentResolve(spec, state.path, state.path, true)
  } else if (source === 'fetch') {
    meta.resolved = spec.fetchSpec
  }
  const infer = choose(rules.infer, read)
  if (infer === 'archive') {
    const archive = versionFromTgz(spec.name, spec.fetchSpec) || versionFromTgz(spec.name, meta.resolved)
    if (archive) {
      meta.version = archive.version
      if (archive.name !== name) {
        meta.name = archive.name
      }
    }
  } else if (infer === 'alias') {
    meta.name = spec.subSpec.name
    meta.version = spec.subSpec.fetchSpec
  } else if (infer === 'exact') {
    meta.version = spec.fetchSpec
  }
  if (lock.bundled) {
    meta.inBundle = true
  }
  packages[loc] = meta
  return meta
}

const loadRecord = (state, loc, name, lock) => {
  const row = fromRecord(state, loc, name, lock)
  if (lock.dependencies) {
    for (const child in lock.dependencies) {
      const key = decide('child', row.link ? row.resolved : loc, child)
      loadRecord(state, key, child, lock.dependencies[child])
    }
  }
}

const lookup = (state, loc, name) => {
  for (const path of decide('resolve', loc, name)) {
    if (state.data.packages[path]) {
      return state.data.packages[path]
    }
  }
  return null
}

const convert = (state, pkg) => {
  loadRecord(state, '', null, state.data)
  copyPackage(() => pkg, state.data.packages[''])
  for (const loc in state.data.packages) {
    const meta = state.data.packages[loc]
    if (meta.requires && loc) {
      for (const name in meta.requires) {
        const child = lookup(state, loc, name)
        const field = choose(rules.field, {
          optional: () => child?.optional,
          parentOptional: () => meta.optional,
          dev: () => child?.dev,
          parentDev: () => meta.dev,
        })
        if (!meta[field]) {
          meta[field] = {}
        }
        meta[field][name] = meta.requires[name]
      }
      delete meta.requires
    }
  }
}

const descend = (lock, path) => {
  for (const key of path) {
    if (!lock || !lock.dependencies) {
      return null
    }
    lock = lock.dependencies[key]
  }
  return lock || null
}

const locate = (state, nodePath) => {
  if (!state.data) {
    throw new Error(rules.notLoaded)
  }
  return relpath(state.path, resolve(state.path, nodePath))
}

const remove = (state, waiting, nodePath) => {
  const loc = locate(state, nodePath)
  waiting.delete(loc)
  delete state.data.packages[loc]
  const { parent, name } = decide('path', loc)
  const lock = descend(state.data, parent)
  if (lock && lock.dependencies) {
    delete lock.dependencies[name]
  }
}

const get = (state, waiting, update, nodePath) => {
  const loc = locate(state, nodePath)
  if (waiting.has(loc)) {
    update(loc)
  }
  if (state.data.packages[loc]) {
    return state.data.packages[loc]
  }
  const { name, path } = decide('path', loc)
  return fromRecord(state, loc, name, descend(state.data, path))
}

module.exports = { convert, get, remove, notLoaded: rules.notLoaded }
