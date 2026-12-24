'use strict'

const { resolve, join } = require('node:path')
const check = require('./verify.cjs')
const verify = dir => check(dir, '8750c25d879b1175d30a35885b185caf2fb5f1fed32fadad5169457f3712d07d')
const root = resolve(require('./runtime-root.cjs'), 'lib/vnpm-arborist')
verify(root)
module.exports = {
  verify,
  Hosted: require(join(root, 'node_modules/hosted-git-info')),
  LRUCache: require(join(root, 'node_modules/lru-cache')).LRUCache,
}
