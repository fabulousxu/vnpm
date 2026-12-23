'use strict'

const { readdir, readlink, stat } = require('node:fs/promises')
const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const relpath = require('./arborist/lib/relpath.js')
const plan = (...args) => call('arb.hiddenLock', args)

// Start at node_modules. A package, a scope, and a node_modules directory
// require different descent rules. Do not compare package.json mtimes.
module.exports = async (root, filename, packages) => {
  const start = +(await stat(filename)).mtime
  const seen = new Set([''])
  const local = file => relpath(root, file)

  const walk = async dir => {
    const loc = local(dir)
    seen.add(loc)
    const modified = +(await stat(dir)).mtime
    const [container, problem] = plan('visit', loc, start, modified, !!packages[loc])
    if (problem) {
      throw new Error(problem)
    }
    const parent = container ? dir : resolve(dir, 'node_modules')
    const children = await readdir(parent, { withFileTypes: true }).catch(() => [])
    await Promise.all(children.map(async child => {
      const entry = resolve(parent, child.name)
      if (child.isDirectory() && !child.name.startsWith('.')) {
        await walk(entry)
      } else if (child.isSymbolicLink()) {
        const target = resolve(parent, await readlink(entry))
        const info = await stat(target).catch(() => null)
        seen.add(local(entry))
        if (info?.isDirectory() && !seen.has(local(target))) {
          await walk(target)
        }
      }
    }))
  }

  await walk(resolve(root, 'node_modules'))
  const rows = Object.create(null)
  for (const loc in packages) {
    const { link, resolved } = packages[loc]
    rows[loc] = link && resolved ? { link: true, resolved: resolved.replace(/\\/g, '/') } : {}
  }
  const [marks, dirs] = plan('extra', rows)
  for (const loc of marks) {
    seen.add(loc)
  }
  for (const rel of dirs) {
    await walk(resolve(root, rel))
  }
  const missing = plan('finish', [...seen], Object.keys(rows))
  if (missing) {
    throw new Error(missing)
  }
}
