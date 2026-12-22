'use strict'

const { call } = require('../../bridge.cjs')
const encode = require('../../diff-options.cjs')

const side = (file, previous) => {
  if (file == null) {
    return null
  }
  const { content, mode } = file
  // Strict equality of buffers observes object identity, including when
  // both have zero length. Represent the first object by false.
  const value = Buffer.isBuffer(content) ? !!previous && previous.content !== content : content ?? ''
  return [value, String(mode)]
}

module.exports = async function formatDiff ({ files, opts = {}, refs, versions }) {
  const options = encode(opts)
  const entries = []
  for (const name of files.values()) {
    const a = refs.get('a/' + name)
    entries.push([name, side(a), side(refs.get('b/' + name), a)])
  }
  return call('diff.format', [options, String(versions?.a), String(versions?.b), entries])
}
