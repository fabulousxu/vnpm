'use strict'

const { stat } = require('node:fs/promises')

// Enumerate metadata only. The build command is never run here.
const isNodeGypPackage = async path => (await stat(`${path}/binding.gyp`)).isFile()

module.exports = { isNodeGypPackage }
