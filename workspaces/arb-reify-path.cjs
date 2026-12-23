'use strict'

const { constants, openSync, closeSync, lstatSync } = require('node:fs')
const { mkdir, rename, rm } = require('node:fs/promises')
const { basename, dirname, relative, resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const { problem } = require('./bridge.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.reifyPath', null)
const again = Symbol.for('renamePath')
const directory = constants.O_DIRECTORY | constants.O_RDONLY | constants.O_NOFOLLOW
const blocked = () => problem(rules.code, rules.message)

// Separate a successful mkdir from an EEXIST race. A sibling may
// have created the same directory while we awaited the system call.
const createChild = async (name, path, first) => {
  let created = false
  let failure
  try {
    await mkdir(name)
    created = true
  } catch (error) {
    failure = error
  }
  const action = choose(rules.creation, {
    created: () => created,
    first: () => first,
    exists: () => failure?.code === 'EEXIST',
    directory: () => lstatSync(name, { throwIfNoEntry: false })?.isDirectory(),
  })
  if (action === 'throw') {
    if (failure?.path === name) {
      failure.path = path
      failure.message = failure.message.replace(name, () => path)
    }
    throw failure
  }
  if (action === 'blocked') {
    throw blocked()
  }
  return action === 'record'
}

// Linux development adapter. Never follow a link in a parent component.
// Keep the descriptor open for each attempt. A retry checks the parents again.
// Record the first directory we actually created, as recursive mkdir does.
const directoryAt = async (path, create, visit, register) => {
  let fd = openSync('/', directory)
  let made
  let prefix = ''
  try {
    for (const component of resolve(path).split('/').filter(Boolean)) {
      prefix += '/' + component
      const name = '/proc/self/fd/' + fd + '/' + component
      const current = lstatSync(name, { throwIfNoEntry: false })
      if (!current) {
        if (!create) {
          throw problem('ENOENT', 'Missing directory')
        }
        if (await createChild(name, prefix, made === undefined)) {
          made = prefix
          register?.(prefix)
        }
      } else if (!current.isDirectory()) {
        throw blocked()
      }
      const old = fd
      fd = openSync(name, directory)
      closeSync(old)
    }
    return await visit('/proc/self/fd/' + fd, made)
  } finally {
    closeSync(fd)
  }
}

const parent = (path, create, visit) =>
  directoryAt(dirname(path), create, dir => visit(dir + '/' + basename(path)))

// Node reports the exact operands it received. The external API must
// retain the project's paths when surfacing a native rename error.
const relocate = async (source, target, from, to) => {
  try {
    return await rename(source, target)
  } catch (error) {
    if (error.syscall === 'rename') {
      error.path = from
      error.dest = to
      error.message = error.message.replace(source, () => from).replace(target, () => to)
    }
    throw error
  }
}

const move = async (arb, from, to, retried) => {
  if (!from || !to) {
    throw new TypeError(rules.required)
  }
  const src = resolve(from)
  const dst = resolve(to)
  call('arb.reifyPath', ['pair', relative(arb.path, src), relative(arb.path, dst)])
  try {
    return await parent(dst, true, target => parent(src, false, source => relocate(source, target, from, to)))
  } catch (error) {
    const decision = choose(rules.retry, {
      missing: () => error.code === 'ENOENT', retried: () => retried,
      exists: () => error.code === 'EEXIST', nonempty: () => error.code === 'ENOTEMPTY',
    })
    if (decision === 'ignore') {
      return null
    }
    if (decision === 'again') {
      return arb[again](from, to, true)
    }
    if (decision === 'replace') {
      return parent(dst, false, target => parent(src, false, async source => {
        await rm(target, { recursive: true, force: true })
        return relocate(source, target, from, to)
      }))
    }
    throw error
  }
}

module.exports = { directoryAt, parent, move }
