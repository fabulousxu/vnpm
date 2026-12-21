'use strict'

const { root, spawn } = require('./child.cjs')
const { log } = require('./log.cjs')
const environment = require('./hook-env.cjs')

const running = new Set()
const forward = signal => {
  for (const child of running) {
    child.kill(signal)
  }
}
const signals = ['SIGINT', 'SIGTERM']
const track = child => {
  if (!running.size) {
    for (const signal of signals) {
      process.on(signal, forward)
    }
  }
  running.add(child)
  const stop = () => {
    if (running.delete(child) && !running.size) {
      for (const signal of signals) {
        process.off(signal, forward)
      }
    }
  }
  child.once('exit', stop)
  child.once('error', stop)
}

// Foreground hooks for JS library calls. The caller supplies a trusted
// project and explicitly controls whether hooks are enabled.
module.exports = async ({ path, event, pkg, scriptShell, env }) => {
  if (!path || typeof path !== 'string') {
    throw new TypeError('valid path not provided to runScript')
  }
  if (scriptShell !== undefined && typeof scriptShell !== 'string') {
    throw new TypeError('invalid scriptShell option provided to runScript')
  }
  const script = pkg.scripts?.[event]
  if (!script) {
    return { code: 0, signal: null }
  }
  log.notice('run', pkg._id ? `${pkg._id} ${event}` : event)
  log.notice('run', script.trim())
  process.emit('input', 'start')
  try {
    const vars = await environment(root, path, event, script, pkg, { ...process.env, ...env })
    const task = spawn(script, [], {
      env: vars, cwd: path, shell: scriptShell ?? true, stdio: 'inherit',
    }, { event, script, pkgid: pkg._id, path })
    track(task.process)
    try {
      return await task
    } catch (err) {
      if (err.signal) {
        process.kill(process.pid, err.signal)
        await new Promise(resolve => setTimeout(resolve, 500))
      }
      throw err
    }
  } finally {
    process.emit('input', 'end')
  }
}
