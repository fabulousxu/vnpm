'use strict'

const Arborist = require('./arborist/index.js')
module.exports = Object.assign(Arborist, {
  Arborist,
  Node: require('./node.js'),
  Link: require('./link.js'),
  Edge: require('./edge.js'),
  Shrinkwrap: require('./shrinkwrap.js'),
  PackageExtensions: require('./package-extensions.js'),
  NpmExtension: require('./npm-extension.js'),
})
