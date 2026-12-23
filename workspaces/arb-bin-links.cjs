'use strict'

const { dirname, resolve, relative } = require('node:path')
const { mkdirSync, readlinkSync, realpathSync, renameSync, symlinkSync, unlinkSync } = require('node:fs')
const { randomUUID } = require('node:crypto')
const { errno } = require('node:os').constants
const { call } = require('./arb-client.cjs')
const { problem } = require('./bridge.cjs')
const choose = require('./arb-decision.cjs')
const { normalize, directory, inside } = require('./arb-bin-check.cjs')
const { source, stat, parent } = require('./arb-bin-file.cjs')
const { settle } = require('./arb-rebuild-set.cjs')
const { order } = require('./arb-ideal-queue.cjs')

const rules = call('arb.binLinks', null)
const removed = Symbol.for('trashList')
const handle = Symbol.for('handleOptionalFailure')
const seen = new Set()
const unsafe = () => problem('EUNSAFEBIN', 'Unsupported bin destination')

// The .bin directory and the final link both live under checked directory
// descriptors. Never remove a directory to publish an executable.
const publish = async (path, to, from, force) => {
  const dir = dirname(to)
  if (!await parent(dir, entry => {
    if (!stat(entry)) {
      mkdirSync(entry)
    }
    return true
  })) {
    throw unsafe()
  }
  return parent(to, entry => {
    const current = stat(entry)
    const previous = current?.isSymbolicLink() && readlinkSync(entry)
    const action = choose(rules.action, {
      present: () => current, link: () => previous, same: () => previous === from,
      own: () => inside(path, resolve(dir, previous)), force: () => force,
    })
    if (action === 'skip') {
      return false
    }
    if (action === 'create') {
      symlinkSync(from, entry, 'file')
      return true
    }
    if (action === 'conflict') {
      throw Object.assign(new Error(`EEXIST: file already exists, symlink '${from}' -> '${to}'`),
        { errno: -errno.EEXIST, code: 'EEXIST', syscall: 'symlink', path: from, dest: to })
    }
    if (!current.isFile() && !current.isSymbolicLink()) {
      throw unsafe()
    }
    const temporary = dirname(entry) + '/.vnpm-' + randomUUID()
    symlinkSync(from, temporary, 'file')
    try {
      renameSync(temporary, entry)
    } catch (error) {
      unlinkSync(temporary)
      throw error
    }
    return true
  })
}

const install = async (node, path, to, file, force) => {
  if (!choose(rules.reserve, { seen: () => seen.has(to) })) {
    return false
  }
  // Reserving a name precedes all source inspection, even for a missing
  // file. A logical link still points at the installed path.
  seen.add(to)
  const from = relative(dirname(to), resolve(path, file))
  let root = path
  if (node.isLink) {
    root = resolve(node.target.path)
    let actual
    try {
      actual = realpathSync.native(path)
    } catch (error) {
      if (error.code === 'ENOENT') {
        return false
      }
      throw error
    }
    if (actual !== root) {
      throw unsafe()
    }
  }
  const result = await source(root, file.replace(/\/+$/, ''), () => publish(path, to, from, force))
  return result ? null : false
}

const links = async (arb, node) => {
  const pkg = node.package
  const path = node.path
  const top = !!(node.isTop || node.globalTop)
  const force = arb.options.force
  const global = !!node.globalTop
  if (choose(rules.skip, { top: () => top, global: () => global })) {
    return
  }
  normalize(pkg)
  if (!pkg.bin) {
    return []
  }
  const base = directory(path, top)
  const replace = choose(rules.replace, { forced: () => force, local: () => !top })
  return Promise.all(Object.entries(pkg.bin).map(([name, value]) =>
    install(node, path, resolve(base, name), value, replace)))
}

const create = async (arb, state, node) => {
  if (arb[removed].has(node.path)) {
    return
  }
  const timer = rules.timer + ':' + node.location
  process.emit('time', 'start', timer)
  const work = links(arb, node)
  await (state.handleOptionalFailure ? arb[handle](node, work) : work)
  process.emit('time', 'end', timer)
}

const bins = async (arb, state) => {
  const queue = state.queues.bin
  if (queue.length) {
    process.emit('time', 'start', rules.timer)
    await settle(queue.sort(order).map(node => create(arb, state, node)))
    process.emit('time', 'end', rules.timer)
  }
}

module.exports = { bins, links }
