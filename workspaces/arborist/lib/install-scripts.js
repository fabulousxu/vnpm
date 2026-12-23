'use strict'

const { readFile } = require('node:fs/promises')
const { resolve } = require('node:path')
const { call } = require('../../arb-script-client.cjs')
const choose = require('../../arb-decision.cjs')
const { isNodeGypPackage } = require('../../arb-gyp.cjs')
const rules = call('arb.installScripts', null)

const includePrepare = node => {
  if (typeof node.isRegistryDependency === 'boolean') {
    return !node.isRegistryDependency
  }
  return node.resolved && call('arb.installScripts', `${node.resolved}`)
}

const collect = (node, scripts, result) => {
  for (const key of rules.events) {
    if (scripts[key]) {
      result[key] = scripts[key]
    }
  }
  if (scripts[rules.prepare] && includePrepare(node)) {
    result[rules.prepare] = scripts[rules.prepare]
  }
}

// Only scripts and the installed version are relevant. Preserve the
// difference between a missing manifest and a parse or read failure.
const read = async path => {
  let data
  try {
    const text = await readFile(resolve(path, 'package.json'), 'utf8')
    data = JSON.parse(text.replace(/^\uFEFF/, ''))
  } catch (error) {
    return { missing: error.code === 'ENOENT' || error.code === 'ENOTDIR' }
  }
  if (data === null || typeof data !== 'object') {
    return { missing: false }
  }
  const pkg = Array.isArray(data) ? {} : data
  return { missing: false, pkg: call('arb.installScripts', ['disk', pkg]) }
}

const getInstallScripts = async node => {
  const pkg = node.package || {}
  const result = {}
  collect(node, pkg.scripts || {}, result)
  let native = choose(rules.native, {
    noPre: () => !result.preinstall, noInstall: () => !result.install, enabled: () => pkg.gypfile !== false,
  }) && await isNodeGypPackage(node.path).catch(() => false)
  if (choose(rules.checkVersion, { detected: () => native, version: () => pkg.version })) {
    const disk = await read(node.path)
    native = choose(rules.accept, {
      missing: () => disk.missing, loaded: () => disk.pkg, same: () => disk.pkg.version === pkg.version,
    })
  }
  if (native) {
    result.install = rules.build
  }
  if (choose(rules.hydrate, {
    empty: () => Object.keys(result).length === 0, marked: () => node.hasInstallScript === true,
  })) {
    const disk = await read(node.path)
    collect(node, disk.pkg?.scripts || {}, result)
    if (!Object.keys(result).length) {
      result.install = rules.placeholder
    }
  }
  return result
}

module.exports = getInstallScripts
module.exports.getInstallScripts = getInstallScripts
