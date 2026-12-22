'use strict'

const { call } = require('../../bridge.cjs')
const encode = require('../../diff-options.cjs')

const side = file => file == null ? null : [file.content ?? '', String(file.mode)]

module.exports = async function formatDiff ({ files, opts = {}, refs, versions }) {
  const options = encode(opts)
  const entries = []
  for (const name of files.values()) {
    entries.push([name, side(refs.get('a/' + name)), side(refs.get('b/' + name))])
  }
  return call('diff.format', [options, String(versions?.a), String(versions?.b), entries])
}
