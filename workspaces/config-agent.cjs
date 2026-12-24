'use strict'

const { call: callSync } = require('./config-client.cjs')
const ci = require('./config-ci.cjs')
const text = value => typeof value === 'string' ? value : null

const agent = {
  flatten (key, obj, flat) {
    const value = obj[key]
    const name = ci.name?.toLowerCase() || ''
    let host = ''
    let runner = ''
    if (ci.GITHUB_ACTIONS) {
      const server = (process.env.GITHUB_SERVER_URL || '').trim()
      runner = process.env.RUNNER_ENVIRONMENT || ''
      try {
        host = new URL(server).hostname.toLowerCase()
      } catch {
        // An unparseable URL has no CI host designation.
      }
    }
    const ws = !!(obj.workspaces || (obj.workspace && obj.workspace.length))
    // Custom objects can observe the first replace before npm-version is read.
    const first = typeof value === 'string' ? value : value.replace(/\{node-version\}/gi, process.version)
    const version = obj['npm-version']
    const args = [text(value), text(version), process.version,
      process.platform, process.arch, name, !!ci.GITHUB_ACTIONS, host, runner, ws]
    // Primitive strings, including dollar replacements, have a complete Lean
    // implementation. Observable JS conversions use the original callback path.
    if (typeof value === 'string' && typeof version === 'string') {
      args.unshift('render')
    }
    const result = callSync('config.agent', args)
    if (typeof result === 'string') {
      flat.userAgent = result
    } else {
      const start = typeof value === 'string' ? value.replace(/\{node-version\}/gi, process.version) : first
      flat.userAgent = start.replace(/\{npm-version\}/gi, version)
        .replace(/\{platform\}/gi, process.platform).replace(/\{arch\}/gi, process.arch)
        .replace(/\{workspaces\}/gi, result[1]).replace(/\{ci\}/gi, result[0]).trim()
    }
    process.env.npm_config_user_agent = flat.userAgent
  },
}

const bind = (name, defs) => {
  if (name === 'user-agent') {
    return agent.flatten
  }
  if (name === 'workspace' || name === 'workspaces') {
    const flatten = (key, obj, flat) => {
      defs['user-agent'].flatten('user-agent', obj, flat)
      if (name === 'workspaces') {
        flat.workspacesEnabled = obj[key] !== false
      }
    }
    return flatten
  }
}

module.exports = { bind }
