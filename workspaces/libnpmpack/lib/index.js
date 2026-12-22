'use strict'

const { problem } = require('../../bridge.cjs')
const input = require('../../pack-input.cjs')
const source = require('../../pack-source.cjs')
const directory = require('../../pack-directory.cjs')
const file = require('../../pack-file.cjs')
const remote = require('../../pack-remote.cjs')
const registry = require('../../pack-registry.cjs')
const git = require('../../pack-git.cjs')

module.exports = async function pack (spec = 'file:.', options = {}) {
  const opts = { ...options }
  const [route, raw, entry] = await input(spec, opts)
  switch (route) {
    case 'directory':
      source.cutoff(opts)
      return directory.build(entry, opts)
    case 'file':
      source.cutoff(opts)
      return file.build(entry, opts)
    case 'remote':
      source.cutoff(opts)
      return remote.build(entry, opts)
    case 'registry':
      return registry.build(entry, opts)
    case 'git':
      return git.build(raw, entry, opts)
    default:
      throw problem('EAPIPROTOCOL', 'Unknown pack source')
  }
}
