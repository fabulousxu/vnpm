'use strict'

const { resolve } = require('node:path')
const { homedir } = require('node:os')
const { callSync } = require('./bridge.cjs')
const { send } = require('./binary.cjs')
const { compress } = require('./pack-source.cjs')

const plan = (manifest, opts) => {
  const top = resolve(opts.where || process.cwd())
  const [dir, registry] = callSync('diff.route', [
    process.cwd(), homedir(), top, manifest._resolved, manifest._from || '',
  ])
  return { top, dir, registry }
}

const archive = async ({ top, dir }, manifest) => {
  const { body } = await send('diff.installed', [top, dir, manifest.bin])
  return compress(body)
}

module.exports = { plan, archive }
