#!/usr/bin/env node
'use strict'

const { execute, nativePath } = require('./launcher.cjs')
try {
  execute(nativePath('vnpm-prefix'), [])
} catch (error) {
  console.error('vnpm: ' + error.message)
  process.exitCode = 1
}
