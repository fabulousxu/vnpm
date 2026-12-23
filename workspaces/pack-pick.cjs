'use strict'

const { call } = require('./bridge.cjs')

// Preserve the objects from the caller. In particular, pick errors can
// reference the caller's Date and the actual dist-tags from the document.
const failure = (data, doc, opts) => {
  const error = new Error(data.message)
  const { name } = doc
  const { before = null, avoid = null } = opts
  const { code, type, wanted, versions, defaultTag } = data
  switch (data.variant) {
    case 'empty':
      return Object.assign(error, { code, name, type, wanted, before, versions })
    case 'avoid':
      return Object.assign(error, { code, name, wanted, avoid, before, versions })
    case 'missing':
      return Object.assign(error, { code, type, wanted, versions, name, distTags: doc['dist-tags'], defaultTag })
    default:
      return code ? Object.assign(error, { code }) : error
  }
}

const settings = opts => {
  const date = opts.before ? new Date(opts.before) : null
  return {
    before: date ? String(date.getTime()) : null,
    display: date?.toLocaleString(),
    node: opts.nodeVersion === undefined ? process.version : opts.nodeVersion,
    npm: opts.npmVersion,
    defaultTag: opts.defaultTag || 'latest',
    staged: !!opts.includeStaged,
    avoid: opts.avoid,
    strict: !!opts.avoidStrict,
  }
}

const applySelection = (doc, opts, [ok, edit, data]) => {
  let result
  if (edit) {
    const [copy, table, key, bin] = edit
    const versions = table === 'versions' ? doc.versions : doc[table].versions
    const source = versions[key]
    result = copy ? { ...source } : source
    if (copy && ok) {
      for (const key of ['_shouldAvoid', '_outsideDependencyRange', '_isSemVerMajor']) {
        if (Object.hasOwn(data, key)) {
          result[key] = data[key]
        }
      }
    }
    if (bin === null) {
      delete result.bin
    } else {
      result.bin = bin
    }
  }
  if (!ok) {
    throw failure(data, doc, opts)
  }
  return result ?? data
}

const pick = async (doc, wanted, opts) =>
  applySelection(doc, opts, await call('pack.pick', [doc, wanted, settings(opts)]))

module.exports = { pick, failure, settings, applySelection }
