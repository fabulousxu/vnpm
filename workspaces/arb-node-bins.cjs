'use strict'

const { basename, dirname, resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const skip = call('arb.nodeBins', null)

// Only pass the bin entries. Other manifest fields may be circular and
// path.basename must raise the host error for invalid array elements.
const entries = ({ bin, name }) => {
  if (typeof bin === 'string') {
    return name && bin ? [[String(name), bin]] : []
  }
  if (Array.isArray(bin)) {
    const group = Object.create(null)
    for (const target of bin) {
      group[basename(target)] = target
    }
    bin = group
  }
  const result = []
  if (bin && typeof bin === 'object') {
    for (const key of Object.keys(bin)) {
      if (typeof bin[key] === 'string') {
        result.push([key, bin[key]])
      }
    }
  }
  return result
}

module.exports = windows => class NodeBins {
  get binPaths () {
    if (!this.parent) {
      return []
    }
    const { package: pkg, path, global, globalTop: top } = this
    if (choose(skip, { top: () => top, global: () => global })) {
      return []
    }
    const data = { ...pkg }
    const bins = entries(data)
    const parent = dirname(path)
    const modules = basename(parent) === 'node_modules' ? parent : dirname(parent)
    const root = !top ? modules : windows ? dirname(modules) : dirname(dirname(modules))
    const [folder, names, suffixes, manuals] = call('arb.nodeBins', [!!top, windows, bins])
    const paths = []
    for (const name of names) {
      const file = resolve(root, folder, name)
      for (const suffix of suffixes) {
        paths.push(file + suffix)
      }
    }
    if (!manuals || !Array.isArray(data.man) || !data.man.length) {
      return paths
    }
    const pages = []
    for (const item of data.man) {
      const page = call('arb.nodeBins', ['page', `${item}`])
      if (!page) {
        return paths
      }
      // A value coerced by the section test must still pass the native
      // path type check before advancing the iterator.
      basename(item, '.gz')
      pages.push(resolve(root, 'share', 'man', ...page))
    }
    return paths.concat(pages)
  }
}
