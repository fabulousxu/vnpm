'use strict'

const { join } = require('node:path')
const { call } = require('./arb-client.cjs')
const { glob, minimatch } = require('./provider.cjs')
const { folderName } = require('./arb-lock-meta.cjs')
const { patterns } = require('./arb-workspace-map.cjs')
const { normalize } = require('./arb-manifest.cjs')
const step = (...args) => call('arb.workspaceDisk', args)
const rules = call('arb.workspaceDisk', null)

const discover = async (opts = {}) => {
  if (!opts?.pkg) {
    throw Object.assign(new TypeError(rules.absent), { code: 'EMAPWORKSPACESPKG' })
  }
  if (!opts.cwd) {
    opts.cwd = process.cwd()
  }
  const { positive, negative } = patterns(opts.pkg.workspaces)
  if (!positive.length && !negative.length) {
    return new Map()
  }
  const matches = await glob(step('folders', positive), {
    ...opts, ignore: [...opts.ignore || [], rules.ignore, ...negative],
  })
  matches.sort((a, b) => a.localeCompare(b, 'en'))
  const groups = positive.map(pattern => matches.filter(item =>
    minimatch(item, pattern, { partial: true, windowsPathsNoEscape: true })))
  const hits = new Map()
  for (const item of call('arb.workspaceMap', ['order', groups, []])) {
    let member
    try {
      member = await normalize(join(opts.cwd, item))
    } catch (error) {
      if (rules.skip.includes(error.code)) {
        continue
      }
      throw error
    }
    const name = member.content.name || folderName(member.path)
    if (!hits.has(name)) {
      hits.set(name, [])
    }
    hits.get(name).push(member.path)
  }

  const paths = step('validate', Array.from(hits, ([name, paths]) => [String(name), paths]))
  return new Map(Array.from(hits.keys(), (name, index) => [name, paths[index]]))
}

module.exports = discover
