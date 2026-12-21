#!/usr/bin/env node
'use strict'

const { spawnSync } = require('node:child_process')
const { nativePath, execute } = require('./launcher.cjs')
const [command, ...args] = process.argv.slice(2)
try {
  const selected = spawnSync(nativePath('vnpm-prefix'), ['--select', command || 'npm'],
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] })
  if (selected.error) throw selected.error
  if (selected.status !== 0) throw new Error('Could not determine Node.js install directory')
  execute(JSON.parse(selected.stdout), args)
} catch (error) {
  console.error(error.message)
  process.exitCode = 1
}
