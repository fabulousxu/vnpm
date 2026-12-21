'use strict'

const { call } = require('../../bridge.cjs')
const { plan } = require('../../version.cjs')
const git = require('../../git.cjs')
const run = require('../../run-script.cjs')
const { log } = require('../../log.cjs')
const retrieve = require('./retrieve-tag.js')
const clean = require('./enforce-clean.js')
const read = require('./read-json.js')
const write = require('./write-json.js')
const commit = require('./commit.js')
const tag = require('./tag.js')

const update = async ({ path, pkg }, next) => {
  pkg.version = next
  delete pkg._id
  await write(path + '/package.json', pkg)
  const lock = path + '/package-lock.json'
  // As in libnpmversion, the lock is optional. A failed lock update never
  // stages the existing file or suppresses a manifest write failure.
  try {
    const doc = await read(lock)
    doc.version = next
    if (doc.packages?.['']) {
      doc.packages[''].version = next
    }
    await write(lock, doc)
    return true
  } catch {
    return false
  }
}

const finish = async (options, next, enabled, locked) => {
  const actions = await call('version.steps', [enabled, locked])
  if (!actions.length) {
    log.verbose('version', 'Not tagging: not in a git repo or no git cmd')
  }
  for (const action of actions) {
    if (action === 'commit') {
      await commit(next, options)
    } else if (action === 'tag') {
      await tag(next, options)
    } else {
      try {
        await git.spawn(['add', options.path + '/' + action], options)
      } catch (error) {
        // Projects can legitimately ignore their lockfiles.
        if (action !== 'package-lock.json') {
          throw error
        }
      }
    }
  }
}

module.exports = async (requested, options) => {
  const { next, steps, env } = await plan(requested, options, retrieve)
  const inside = requested === 'from-git' || await git.is(options)
  const enabled = !!(options.gitTagVersion && inside && await clean(options))
  let locked = false
  for (const step of steps) {
    if (step === 'save') {
      locked = await update(options, next)
    } else if (step === 'git') {
      await finish(options, next, enabled, locked)
    } else {
      await run({ ...options, pkg: options.pkg, stdio: 'inherit', event: step, env: { ...env } })
    }
  }
  return next
}
