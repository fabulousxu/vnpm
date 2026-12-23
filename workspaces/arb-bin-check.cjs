'use strict'

const { basename, dirname, resolve, sep } = require('node:path')
const { readlink } = require('node:fs/promises')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.binCheck', null)

// Only the bin property is normalized in place. A manifest may contain
// references to live nodes and is never passed through JSON as a whole.
const normalize = pkg => {
  if (!pkg.bin) {
    delete pkg.bin
    return
  }
  if (typeof pkg.bin === 'string') {
    if (!pkg.name) {
      delete pkg.bin
      return
    }
    pkg.bin = { [pkg.name]: pkg.bin }
  } else if (Array.isArray(pkg.bin)) {
    pkg.bin = pkg.bin.reduce((result, file) => {
      result[basename(file)] = file
      return result
    }, {})
  } else if (typeof pkg.bin !== 'object') {
    delete pkg.bin
    return
  }
  const orig = pkg.bin
  const pairs = []
  for (const key of Object.keys(orig)) {
    if (typeof orig[key] === 'string') {
      pairs.push([key, orig[key]])
    }
  }
  const entries = call('arb.binCheck', ['clean', pairs])
  if (entries) {
    pkg.bin = entries
  } else {
    delete pkg.bin
  }
}

const directory = (path, top) => {
  const parent = dirname(path)
  const modules = basename(parent) === 'node_modules' ? parent : dirname(parent)
  return top ? resolve(dirname(dirname(modules)), rules.global) : resolve(modules, rules.local)
}

const inside = (path, target) =>
  choose(rules.owned, { same: () => target === path, under: () => target.startsWith(path + sep) })

const conflict = path => Object.assign(new Error(rules.message), { path, code: rules.exists })

const verify = async (path, target) => {
  const ref = await readlink(target).catch(error => {
    if (error.code === 'ENOENT') {
      return null
    }
    throw conflict(target)
  })
  if (ref && !inside(resolve(path).toLowerCase(), resolve(dirname(target), ref).toLowerCase())) {
    throw conflict(target)
  }
}

const check = async (arb, node) => {
  if (!choose(rules.required, { top: () => node.globalTop, normal: () => !arb.options.force })) {
    return
  }
  const { path, package: pkg } = node
  normalize(pkg)
  if (pkg.bin) {
    await Promise.all(Object.keys(pkg.bin).map(name => verify(path, resolve(directory(path, true), name))))
  }
}

module.exports = { check, directory, normalize, inside }
