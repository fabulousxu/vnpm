'use strict'

// Only local version operations. Git arguments are passed as argv, never a
// shell program. No SSH, credential helper or remote operations are needed.
const { stat } = require('node:fs/promises')
const { which, spawn: child } = require('./child.cjs')
const { call } = require('./bridge.cjs')

const binary = which.sync('git', { nothrow: true })
class GitError extends Error {
  shouldRetry () {
    return false
  }
}
class GitUnknownError extends GitError {}
class GitPathspecError extends GitError {}
class GitConnectionError extends GitError {
  #limit
  constructor (message, limit) {
    super(message)
    this.#limit = limit
  }

  shouldRetry (number) {
    return number < this.#limit
  }
}

const spawn = async (args, options) => {
  if (!binary) {
    throw Object.assign(new Error('No git binary found in $PATH'), { code: 'ENOGIT' })
  }
  const argv = await call('version.inspect', args)
  const env = { GIT_ASKPASS: 'echo', ...process.env }
  const task = child(binary, argv, { cwd: options.cwd, shell: false, env, stdioString: true })
  task.stdin.end()
  try {
    return await task
  } catch (e) {
    const error = /pathspec .* did not match any file\(s\) known to git/.test(e.stderr)
      ? new GitPathspecError('The git reference could not be found')
      : new GitUnknownError('An unknown git error occurred')
    throw Object.assign(error, e)
  }
}

const is = async ({ cwd = process.cwd() }) => {
  try {
    await stat(cwd + '/.git')
    return true
  } catch {
    return false
  }
}

const isClean = async options => {
  const status = await spawn(await call('version.inspect', 'status'), options)
  return !status.stdout.trim()
}

module.exports = { is, isClean, spawn, GitPathspecError, GitConnectionError, GitUnknownError }
