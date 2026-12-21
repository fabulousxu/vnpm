'use strict'

const { call } = require('./bridge.cjs')

// Only strings take part in SemVer validation. Keep rejected arguments and
// their identity in JS for exception properties and lazy string coercion.
const string = value => typeof value === 'string' ? value : null
const plan = async (requested, options, retrieve) => {
  const { pkg, preid, allowSameVersion, ignoreScripts } = options
  const current = pkg.version || '0.0.0'
  const tag = typeof current === 'string' && requested === 'from-git' ? await retrieve(options) : null
  const result = await call('version.plan', [
    string(current) ?? true, string(requested), string(preid || ''),
    !!allowSameVersion, !!ignoreScripts, tag,
  ])
  if (!result) {
    throw Object.assign(new Error('Invalid version: ' + requested), { current, requested })
  }
  if (result.same) {
    throw Object.assign(new Error('Version not changed'), { current, requested, newVersion: result.same })
  }
  return result
}

const command = (action, version, options) => {
  const { allowSameVersion, message } = options
  const commit = action === 'commit'
  const flag = commit ? options.commitHooks !== false : `${options.tagVersionPrefix}`
  const sign = commit ? options.signGitCommit : options.signGitTag
  return call('version.command', [action, version, flag, !!allowSameVersion, !!sign, message])
}

module.exports = { plan, command }
