'use strict'

const { existsSync } = require('node:fs')
const { join } = require('node:path')
const { spawn, spawnSync } = require('node:child_process')

const nativePath = name => {
  const file = name + (process.platform === 'win32' ? '.exe' : '')
  const installed = join(__dirname, file)
  if (existsSync(installed)) return installed
  const source = join(__dirname, '..', '.lake', 'build', 'bin', file)
  if (existsSync(join(__dirname, '..', 'lakefile.toml')) && existsSync(source)) return source
  throw new Error('missing ' + file + ' in this installation. Run lake build in the vnpm source tree.')
}

const execute = (file, args) => {
  if (process.platform !== 'win32' && typeof process.execve === 'function') {
    process.execve(file, [file, ...args], process.env)
  } else {
    const { error, signal, status } = spawnSync(file, args, { stdio: 'inherit' })
    if (error) throw error
    if (signal) process.kill(process.pid, signal)
    process.exitCode = status ?? 1
  }
}

const run = name => {
  try {
    const file = nativePath(name)
    const ExitHandler = require('../lib/cli/exit-handler.js')
    const handler = new ExitHandler()
    const child = spawn(file, process.argv.slice(2), { stdio: 'inherit' })
    let error
    const signals = process.platform === 'win32' ? [] : ['SIGINT', 'SIGTERM', 'SIGHUP', 'SIGQUIT']
    const forward = signal => {
      if (child.exitCode === null && child.signalCode === null) child.kill(signal)
    }
    for (const signal of signals) process.on(signal, forward)
    child.on('error', err => { error = err })
    child.once('close', (status, signal) => {
      for (const name of signals) process.removeListener(name, forward)
      handler.exit(status, signal, error)
    })
  } catch (error) {
    console.error('vnpm: ' + error.message)
    process.exitCode = 1
  }
}

module.exports = { nativePath, execute, run }
