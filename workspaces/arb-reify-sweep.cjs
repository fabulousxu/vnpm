'use strict'

const { existsSync } = require('node:fs')
const { readdir, readlink, rmdir } = require('node:fs/promises')
const { resolve, relative } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { directoryAt, parent } = require('./arb-reify-path.cjs')
const { remove } = require('./arb-reify-trash.cjs')
const { settle } = require('./arb-rebuild-set.cjs')
const plan = input => call('arb.reifySweep', input)
const rules = plan(null)
const warn = (message, error) => process.emit('log', 'warn', 'cleanup', message, error)
const trace = (...args) => process.emit('log', 'silly', 'reify', ...args)

// The upstream sweep tolerates missing or unreadable entries. Keep
// unexpected errors visible, including errors from the protocol bridge.
const optional = (error, fallback) => {
  if (['ENOENT', 'ENOTDIR', 'ENOTEMPTY', 'EEXIST', 'EACCES', 'EPERM', 'EINVAL', 'EUNSAFEPATH'].includes(error.code)) {
    return fallback
  }
  throw error
}
const list = async (dir, visit) => {
  try {
    return await directoryAt(dir, false, async base => {
      const items = await readdir(base, { withFileTypes: true })
      return visit(base, items)
    })
  } catch (error) {
    if (error.code === 'EUNSAFEPATH') {
      warn('Cannot scan ' + dir, error)
    }
    return optional(error, [])
  }
}

const scan = dir => list(dir, async (_, items) => {
  const entries = []
  for (const item of items) {
    if (item.name.startsWith('@')) {
      if (item.isDirectory()) {
        const names = await list(resolve(dir, item.name), (_, more) =>
          more.map(child => [item.name + '/' + child.name, child]))
        for (const pair of names) {
          entries.push(pair)
        }
      }
    } else {
      entries.push([item.name, item])
    }
  }
  return entries
})

const inspect = async (dir, name, item) => {
  if (item.isSymbolicLink()) {
    return parent(resolve(dir, name), false, path => readlink(path)).catch(er => optional(er, null))
  }
  if (item.isDirectory()) {
    return directoryAt(resolve(dir, name), false, path =>
      existsSync(resolve(path, rules.manifest))).catch(er => optional(er, false))
  }
  return null
}

const erase = async (dir, group, names) => {
  if (!names.length) {
    return
  }
  trace(rules[group], names)
  const recursive = group !== 'bins'
  await settle(names.map(name => remove(resolve(dir, name), recursive)
    .catch(error => warn(rules[group + 'Failure'] + name, error))))
  if (recursive) {
    const scopes = new Set(names.filter(name => name.startsWith('@')).map(name => name.split('/')[0]))
    // Only rmdir can remove an empty scope without also deleting a new
    // child that arrived after enumeration.
    await settle([...scopes].map(scope =>
      parent(resolve(dir, scope), false, path => rmdir(path)).catch(er => optional(er))))
  }
}

const clean = async (arb, name, kept) => {
  const dir = resolve(arb.path, name)
  const rows = []
  for (const [entry, item] of await scan(dir)) {
    if (!entry.startsWith('.') && !kept.names.has(entry)) {
      rows.push([entry, await inspect(dir, entry, item)])
    }
  }
  await erase(dir, 'entries', plan(['entries', arb.path, name, [...kept.names], rows]))
  const bin = resolve(dir, rules.bin)
  const shims = await list(bin, (base, items) =>
    items.map(({ name }) => [name, existsSync(resolve(base, name))]))
  await erase(bin, 'bins', plan(['bins', [...kept.bins], shims]))
}

const inventory = arb => {
  const keys = new Set()
  const directories = new Map()
  for (const node of arb.idealTree.children.values()) {
    const location = node.location
    const role = choose(rules.role, {
      store: () => node.isInStore, link: () => node.isLink, implicit: () => node.isUndeclaredWorkspaceLink,
    })
    if (role === 'ignore') {
      continue
    }
    const entry = plan([role, location])
    if (role === 'key') {
      keys.add(entry)
    } else if (entry) {
      const [dir, name] = entry
      if (!directories.has(dir)) {
        directories.set(dir, { names: new Set(), bins: new Set() })
      }
      const kept = directories.get(dir)
      kept.names.add(name)
      const bin = node.package?.bin
      if (bin && typeof bin === 'object') {
        for (const name of Object.keys(bin)) {
          kept.bins.add(name)
        }
      }
    }
  }
  const filter = arb.options.workspaces
  const filtered = Array.isArray(filter) && filter.length > 0
  const extra = filtered ? [] : [rules.modules]
  for (const node of arb.idealTree.fsChildren) {
    if (!filtered || filter.includes(node.packageName) || filter.includes(node.name)) {
      const dir = plan(['owner', relative(arb.path, node.path)])
      if (dir !== null) {
        extra.push(dir)
      }
    }
  }
  if (filtered && arb.options.includeWorkspaceRoot) {
    extra.push(rules.modules)
  }
  const dirs = plan(['dirs', filtered, [...directories.keys()], extra])
  return { keys, directories, dirs }
}

const sweep = async (arb, linked) => {
  const mode = choose(rules.mode, {
    write: () => !arb.options.dryRun, install: () => !arb.options.packageLockOnly,
    linked: () => linked, full: () => !arb.options.workspaces.length,
    enabled: () => arb.options.workspacesEnabled,
  })
  if (mode === 'skip') {
    return
  }
  const store = resolve(arb.path, rules.modules, rules.store)
  if (mode === 'stale') {
    if (await parent(store, false, path => existsSync(path)).catch(er => optional(er, false))) {
      trace(rules.stale)
      await remove(store, true).catch(error => warn(rules.staleFailure, error))
    }
    return
  }
  const found = (await scan(store)).map(([name]) => name)
  const { keys, dirs, directories } = inventory(arb)
  await erase(store, 'keys', plan(['keys', [...keys], found]))
  for (const dir of dirs) {
    await clean(arb, dir, directories.get(dir) || { names: new Set(), bins: new Set() })
  }
}

module.exports = sweep
