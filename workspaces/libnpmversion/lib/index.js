'use strict'

const read = require('./read-json.js')
const change = require('./version.js')

// Select only public options. In particular, cwd always follows path, and
// pkg remains the same object for the caller and every hook.
module.exports = async (requested, options = {}) => {
  const {
    path = process.cwd(), allowSameVersion = false, tagVersionPrefix = 'v',
    commitHooks = true, gitTagVersion = true, signGitCommit = false, signGitTag = false,
    force = false, ignoreScripts = false, scriptShell, preid = null, message = 'v%s',
  } = options
  const pkg = options.pkg || await read(path + '/package.json')
  return change(requested, {
    path, cwd: path, allowSameVersion, tagVersionPrefix, commitHooks, gitTagVersion,
    signGitCommit, signGitTag, force, ignoreScripts, scriptShell, preid, pkg, message,
  })
}
