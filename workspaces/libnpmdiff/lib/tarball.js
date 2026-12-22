'use strict'

const installed = require('../../diff-installed.cjs')
const fetcher = require('../../diff-fetch.cjs')

module.exports = function tarball (manifest, opts) {
  const route = installed.plan(manifest, opts)
  if (route.dir) {
    return installed.archive(route, manifest)
  }
  const options = { ...opts }
  if (route.registry) {
    options.allowRemote = 'all'
  }
  return fetcher.tarball(manifest._resolved, options, manifest)
}
