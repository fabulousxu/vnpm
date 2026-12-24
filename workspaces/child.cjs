'use strict'

const { resolve, join } = require('node:path')
const check = require('./verify.cjs')
const root = resolve(require('./runtime-root.cjs'), 'lib/vnpm-child')
const verify = dir => check(dir, 'b9680901be7804b2690a6fee12f307f9deda55044d9af8281bc125cea9202695')
verify(root)

module.exports = {
  verify,
  root,
  spawn: require(join(root, 'node_modules/@npmcli/promise-spawn')),
  which: require(join(root, 'node_modules/which')),
}
