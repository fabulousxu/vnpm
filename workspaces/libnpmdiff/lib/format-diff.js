'use strict'

const { call, problem } = require('../../bridge.cjs')

const side = file => file == null ? null : [file.content ?? '', String(file.mode)]

module.exports = async function formatDiff ({ files, opts = {}, refs, versions }) {
  const context = opts.diffUnified === 0 ? 0 : opts.diffUnified || 3
  if (!Number.isSafeInteger(context)) {
    throw problem('EDIFF', 'Expected an integer diff context')
  }
  const options = [
    String(context), !!opts.diffIgnoreAllSpace, !!opts.color, !!opts.diffNameOnly, !!opts.diffNoPrefix,
    String(opts.diffSrcPrefix || ''), String(opts.diffDstPrefix || ''), String(opts.tagVersionPrefix || ''),
  ]
  const entries = []
  for (const name of files.values()) {
    entries.push([name, side(refs.get('a/' + name)), side(refs.get('b/' + name))])
  }
  return call('diff.format', [options, String(versions?.a), String(versions?.b), entries])
}
