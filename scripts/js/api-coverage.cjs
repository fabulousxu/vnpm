'use strict'

// Supplement the original TAP mapping with the paths of the actual JS
// subjects and helpers. Keep every original entry in the include list.
const original = require('../map.js')
const { appendFileSync } = require('node:fs')
const { basename, join } = require('node:path')
const { workspace, coverage } = JSON.parse(process.env.VNPM_API_TAP)
module.exports = file => {
  const targets = [original(file)].flat()
  const root = 'vnpm-adapter/workspaces'
  const extended = targets.map(path => join(root, basename(workspace), path))
  const include = [...targets, ...extended, root + '/*.cjs', root + '/' + basename(workspace) + '/lib/*.js']
  appendFileSync(coverage, JSON.stringify({ file, targets, include }) + '\n')
  return include
}
