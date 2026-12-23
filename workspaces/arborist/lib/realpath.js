'use strict'

const { resolve, dirname, basename } = require('node:path')
const { lstat, readlink } = require('node:fs/promises')
const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const rules = call('arb.realpath', null)

const loop = path => {
  const [message, fields] = call('arb.realpath', ['loop', `${path}`])
  return Object.assign(new Error(message), fields, { path })
}

// Publish the in-flight promise immediately, then replace it with the
// exact Stats object on success. A rejection stays available for reuse.
const load = (file, stats) => {
  const pending = lstat(file).then(item => {
    stats.set(file, item)
    return item
  })
  stats.set(file, pending)
  return pending
}

const child = (dir, base, paths, stats, depth) => {
  const parent = paths.get(dir)
  let file
  const action = choose(rules.entry, {
    missing: () => parent === undefined,
    stat: () => stats.has((file = resolve(parent, base))),
  })
  if (action === 'reject') {
    throw new Error(rules.missing)
  }
  const pending = action === 'reuse' ? Promise.resolve(stats.get(file)) : load(file, stats)
  const remember = actual => {
    paths.set(resolve(dir, base), actual)
    return actual
  }
  return pending.then(item => {
    if (!item.isSymbolicLink()) {
      return remember(file)
    }
    return readlink(file).then(link => {
      const next = resolve(parent, link)
      if (choose(rules.follow, { same: () => next === file }) === 'loop') {
        throw loop(file)
      }
      return realpathCached(next, paths, stats, depth + 1)
    }).then(remember)
  })
}

const realpathCached = (path, paths, stats, depth) => {
  // Callers that omit the starting depth must still reach the bound.
  depth ??= 0
  let file, dir, base
  const action = choose(rules.step, {
    limit: () => depth > rules.maximum,
    known: () => paths.has((file = resolve(path))),
    base: () => (dir = dirname(file), base = basename(file)),
    parent: () => paths.has(dir),
  })
  switch (action) {
    case 'loop':
      throw loop(path)
    case 'cached':
      return Promise.resolve(paths.get(file))
    case 'root':
      paths.set(dir, dir)
      return Promise.resolve(dir)
    case 'child':
      return child(dir, base, paths, stats, depth)
    default:
      return realpathCached(dir, paths, stats, depth + 1)
        .then(() => realpathCached(file, paths, stats, depth + 1))
  }
}

module.exports = realpathCached
