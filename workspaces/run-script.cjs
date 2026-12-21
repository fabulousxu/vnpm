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

// Only foreground scripts receive input events and forwarded signals.
// A piped script has a closed stdin and returns the captured streams.
module.exports = async ({
  path, event, pkg, scriptShell, env = {}, stdio = 'inherit', stdioString, args = [], cmd,
  binPaths = false, nodeGyp, signalTimeout = 500,
}) => {
  if (!path || typeof path !== 'string') {
    throw new TypeError('valid path not provided to runScript')
  }
  if (scriptShell !== undefined && typeof scriptShell !== 'string') {
    throw new TypeError('invalid scriptShell option provided to runScript')
  }
  if (!env || typeof env !== 'object') {
    throw new TypeError('invalid env option provided to runScript')
  }
  if (!Array.isArray(args) || args.some(arg => typeof arg !== 'string')) {
    throw new TypeError('invalid args option provided to runScript')
  }
  if (cmd !== undefined && typeof cmd !== 'string') {
    throw new TypeError('invalid cmd option provided to runScript')
  }
  const script = cmd || pkg.scripts?.[event]
  if (!script) {
    return { code: 0, signal: null }
  }
  const foreground = stdio === 'inherit'
  if (foreground) {
    log.notice('run', pkg._id ? `${pkg._id} ${event}` : event)
    log.notice('run', `${script.trim()} ${args.join(' ')}`.trim())
    process.emit('input', 'start')
  }
  try {
    const bins = binPaths ? [...binPaths] : []
    for (const bin of bins) {
      if (bin.includes(':')) {
        log.warn('run-script', `Path contains delimiter (":"), "${event}" script may not behave as expected.`)
      }
    }
    const vars = await environment(root, path, event, script, pkg, { ...process.env, ...env }, bins)
    vars.npm_config_node_gyp = nodeGyp || env.npm_config_node_gyp || vars.npm_config_node_gyp
    const task = spawn(script, args, {
      env: vars, cwd: path, shell: scriptShell ?? true, stdio, stdioString,
    }, { event, script, pkgid: pkg._id, path })
    if (foreground) {
      track(task.process)
    }
    if (task.stdin) {
      task.stdin.end()
    }
    try {
      return await task
    } catch (err) {
      if (foreground && err.signal) {
        process.kill(process.pid, err.signal)
        await new Promise(resolve => setTimeout(resolve, signalTimeout))
      }
      throw err
    }
  } finally {
    if (foreground) {
      process.emit('input', 'end')
    }
  }
}
