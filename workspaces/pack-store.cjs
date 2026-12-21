'use strict'

const { resolve } = require('node:path')
const { send } = require('./binary.cjs')

const write = (tarball, pkg, destination, dryRun) =>
  send('pack.save', [['file', resolve(destination), pkg, dryRun], tarball.integrity], tarball)
const put = (tarball, cache) =>
  send('pack.save', [['cache', resolve(cache), tarball.from], tarball.integrity], tarball)
const get = (cache, claim) => send('pack.cached', [resolve(cache), claim])

module.exports = { write, put, get }
