'use strict'

const { resolve } = require('node:path')
const { format } = require('node:util')
const { callSync } = require('../../bridge.cjs')
const { env } = process
const active = callSync('arb.debug', ['enabled', env.ARBORIST_DEBUG || '', env.NODE_DEBUG || '',
  env.npm_package_name || '', env.npm_lifecycle_event || '', process.cwd() === resolve(__dirname, '..')])
const color = !!process.stderr.isTTY
const debug = active ? fn => fn() : () => {}

debug.log = (...args) => debug(() => {
  const title = args.shift()
  const message = callSync('arb.debug', ['log', String(process.pid), format(title), format(...args), color])
  console.error(message)
})

module.exports = debug
