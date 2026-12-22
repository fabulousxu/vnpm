'use strict'

const { basename } = require('node:path')
const { call } = require('../../bridge.cjs')

module.exports = async function shouldPrintPatch (path, opts = {}) {
  const force = !!opts.diffText
  // Leave Node's path type errors intact. Forced text accepts non-paths.
  if (!force && typeof path !== 'string') {
    basename(path)
  }
  return call('diff.text', [force ? '' : path, force])
}
