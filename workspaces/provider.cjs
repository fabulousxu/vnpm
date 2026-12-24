'use strict'

const { resolve, join } = require('node:path')
const check = require('./verify.cjs')
const root = resolve(require('./runtime-root.cjs'), 'lib/vnpm-registry')

const verify = dir => check(dir, 'af089db248c00724e0f4497910655af084643cad05b3bf14409c15b9c49937d4')
verify(root)
const library = name => require(join(root, 'node_modules', name))
module.exports = {
  fetch: library('make-fetch-happen'),
  getAgent: library('@npmcli/agent').getAgent,
  CachePolicy: library('make-fetch-happen/lib/cache/policy.js'),
  FetchError: library('minipass-fetch').FetchError,
  NotCachedError: library('make-fetch-happen/lib/cache/errors.js').NotCachedError,
  Parser: library('jsonparse'),
  minimatch: library('minimatch').minimatch,
  glob: library('glob').glob,
  sri: library('ssri'),
  Minipass: library('minipass').Minipass,
  verify,
}
