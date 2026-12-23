'use strict'

const { lstat, rm, symlink, unlink } = require('node:fs/promises')
const { dirname, join, relative } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { parent } = require('./arb-reify-path.cjs')
const retirePath = require('./arborist/lib/retire-path.js')
const rules = call('arb.reifyLink', null)
const trash = Symbol.for('trashList')
const rename = Symbol.for('renamePath')

const info = async (path, create = false) => {
  try {
    return await parent(path, create, async key => {
      try {
        return await lstat(key)
      } catch (error) {
        if (error.path === key) {
          error.path = path
          error.message = error.message.replace(key, () => path)
        }
        throw error
      }
    })
  } catch (error) {
    if (error.code !== 'ENOENT') {
      throw error
    }
  }
}

const validate = async (arb, state, path) => {
  if (choose(rules.skip, { force: () => arb.options.force, seen: () => state.validated.has(path) })) {
    return
  }
  call('arb.reifyLink', ['modules', relative(arb.path, path)])
  const current = await info(path)
  if (choose(rules.valid, { exists: () => current, directory: () => current.isDirectory() })) {
    state.validated.add(path)
  } else {
    process.emit('log', 'warn', 'reify', rules.warning, path)
    // The entry we observed was not a directory. Do not recursively
    // remove a directory that might have replaced it.
    await parent(path, false, entry => unlink(entry))
  }
}

const overridden = node => {
  let target
  return choose(rules.overridden, {
    edge: () => [...node.edgesIn].some(e => choose(rules.edge, {
      root: () => e.from.isRoot, override: () => e.overrides,
    })),
    root: () => node.root, target: () => (target = node.root.target),
    entry: () => target.package.overrides, named: () => target.package.overrides[node.name],
  })
}

const destination = node => {
  const dir = dirname(node.path)
  const target = node.realpath
  let spec
  const route = choose(rules.route, {
    local: () => node.resolved?.startsWith(rules.file), overridden: () => overridden(node),
    file: () => {
      spec = node.root?.target?.package?.overrides?.[node.name]
      return typeof spec === 'string' && spec.startsWith(rules.file)
    },
  })
  if (route === 'override') {
    return call('arb.reifyLink', ['override', dir, node.root.target.path, spec.slice(rules.file.length)])
  }
  if (route === 'stored') {
    return join(node.resolved.slice(rules.file.length))
  }
  return relative(dir, target)
}

const link = async (arb, state, node) => {
  if (node.isUndeclaredWorkspaceLink) {
    return
  }
  call('arb.reifyLink', ['slot', relative(arb.path, node.path)])
  if (choose(rules.save, {
    strict: () => arb.options.strictAllowScripts, enabled: () => !arb.options.ignoreScripts,
    policy: () => !arb.options.dangerouslyAllowAllScripts, fresh: () => !state.retiredPaths[node.path],
  }) && await info(node.path, true)) {
    const retired = retirePath(node.path)
    await arb[rename](node.path, retired)
    state.retiredPaths[node.path] = retired
    arb[trash].add(retired)
  }
  await parent(node.path, true, async path => {
    await rm(path, { recursive: true, force: true })
    await symlink(destination(node), path, rules.type)
    state.createdLinks.add(node.path)
  })
}

module.exports = { validate, destination, link }
