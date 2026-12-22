'use strict'

const { send } = require('../../binary.cjs')

module.exports = async function readTarballs (tarballs, opts = {}) {
  const files = new Set()
  const refs = new Map()
  const filters = opts.diffFiles || []
  for (const { item, prefix } of [].concat(tarballs)) {
    const { metadata } = await send('diff.untar', filters, item)
    for (const [name, content, mode] of metadata) {
      files.add(name)
      refs.set(prefix + name, { content, mode })
    }
  }
  return { files, refs }
}
