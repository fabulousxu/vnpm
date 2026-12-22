'use strict'

const Arborist = require('../../exec-arborist.cjs')
const manifest = require('../../exec-manifest.cjs')
const create = require('../../exec-discover.cjs')
const install = require('../../exec-install.cjs')
const runScript = require('./run-script.js')

const { invoke } = require('../../exec-pure.cjs')
const execute = create({ Arborist, manifest, runScript, install: install(Arborist) })
module.exports = async function exec (opts) {
  return invoke(() => execute(opts))
}
