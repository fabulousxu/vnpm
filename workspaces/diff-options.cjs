'use strict'

const { problem } = require('./bridge.cjs')

module.exports = opts => {
  const context = opts.diffUnified === 0 ? 0 : opts.diffUnified || 3
  if (!Number.isSafeInteger(context)) {
    throw problem('EDIFF', 'Expected an integer diff context')
  }
  return [
    String(context), !!opts.diffIgnoreAllSpace, !!opts.color, !!opts.diffNameOnly, !!opts.diffNoPrefix,
    String(opts.diffSrcPrefix || ''), String(opts.diffDstPrefix || ''), String(opts.tagVersionPrefix || ''),
  ]
}
