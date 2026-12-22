'use strict'

const { resolve } = require('node:path')
const { call } = require('../../bridge.cjs')
const { callSync } = require('../../exec-pure.cjs')
const ciInfo = require('../../exec-ci.cjs')
const runScript = require('../../run-script.cjs')
const { log } = require('../../log.cjs')
const noTTY = require('./no-tty.js')
const isWindows = require('./is-windows.js')

const run = async ({
  args, call: command, flatOptions, locationMsg, path, binPaths, runPath, scriptShell,
}) => {
  const fallback = isWindows ? process.env.ComSpec || 'cmd' : 'sh'
  const [token, tail, change, interactive] = callSync('exec.plan',
    [scriptShell == null ? null : String(scriptShell), fallback, command || '', args])
  const script = token ?? scriptShell
  // Preserve mutation of the caller's argv and the identity passed to
  // the hook. Encoded PowerShell commands have their own argument list.
  if (change === 'encoded') {
    args = tail
  } else if (change !== 'keep') {
    if (change === 'replace') {
      args[0] = script
    }
    args.shift()
  }

  const manifest = await call('exec.manifest', resolve(path || '.'))
  const pkg = { ...manifest, scripts: { ...manifest.scripts, npx: script } }
  if (interactive) {
    const prompt = callSync('exec.prompt', [interactive, !noTTY(), ciInfo.isCI])
    if (prompt.length === 1) {
      return log.warn('exec', prompt[0])
    }
    if (prompt.length === 2) {
      const { chalk } = flatOptions
      const first = chalk.reset(prompt[0])
      const location = chalk.reset(locationMsg || ' at location:\n' + chalk.dim(runPath))
      process.emit('output', 'standard', first + location + chalk.bold(prompt[1]))
    }
  }
  return runScript({
    ...flatOptions, pkg, path: runPath, binPaths, event: 'npx', args, stdio: 'inherit', scriptShell,
  })
}

module.exports = run
