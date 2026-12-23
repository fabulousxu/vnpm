'use strict'

const { call } = require('./arb-client.cjs')
const { problem } = require('./bridge.cjs')
const session = require('./arb-ideal-session.cjs')
const { DepsQueue } = require('./arb-ideal-queue.cjs')
const settings = require('./arb-ideal-settings.cjs')
const init = require('./arb-ideal-init.cjs')
const extensions = require('./arb-ideal-extensions.cjs')
const inflate = require('./arb-ideal-inflate.cjs')
const requests = require('./arb-ideal-requests.cjs')
const build = require('./arb-ideal-build.cjs')
const flags = require('./arb-ideal-flags.cjs')
const finish = require('./arb-ideal-finish.cjs')
const treeCheck = require('./arborist/lib/tree-check.js')
const fetch = require('./arb-ideal-fetch.cjs')
const archive = require('./arb-ideal-extract.cjs')

// Per-Arborist state survives the first build, including the root
// published by init if a later command fails.
const create = options => ({
  ...options, currentDep: null, depsQueue: new DepsQueue(), depsSeen: new Set(),
  requests: new Set(), linkNodes: new Set(), loadFailures: new Set(), manifests: new Map(),
  peerSetSource: new WeakMap(), virtualRoots: new Map(), packageExtensions: null, npmExtension: null,
  mutateTree: false, requestedTreeMutation: false, preferDedupe: false,
  manifest: (...args) => fetch.manifest(...args),
  withTmp: (...args) => archive.withTmp(...args),
  extract: (...args) => archive.extract(...args),
})

const run = (arb, state, supplied) => session(async () => {
  const job = call('arb.idealEntry', !!arb.idealTree)
  if (!job) {
    return arb.idealTree
  }
  const options = settings(arb, state, supplied)
  arb.addTracker(job.tracker)
  try {
    for (const command of job.commands) {
      switch (command) {
        case 'init': await init(arb, state); break
        case 'extensions': await extensions.initialize(arb, state); break
        case 'inflate': await inflate(arb, state); break
        case 'requests': await requests(arb, state, options); break
        case 'build': await build(arb, state); break
        case 'flags': await flags.fix(arb, state); break
        case 'failures': await flags.failures(state); break
        case 'finish': await finish(arb, state, options); break
        default: throw problem('EAPIPROTOCOL', 'Unexpected ideal tree command')
      }
    }
  } finally {
    process.emit('time', 'end', job.tracker)
    arb.finishTracker(job.tracker)
  }
  return treeCheck(arb.idealTree)
})

module.exports = { create, run }
