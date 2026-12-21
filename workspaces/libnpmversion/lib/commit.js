'use strict'

const git = require('../../git.cjs')
const { command } = require('../../version.cjs')

module.exports = async (version, options) =>
  git.spawn(await command('commit', version, options), options)
