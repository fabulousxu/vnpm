'use strict'

const { dirname } = require('node:path')
const { log } = require('./log.cjs')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { resolve } = require('./arb-spec.cjs')
const reset = require('./arborist/lib/reset-dep-flags.js')
const calculate = require('./arborist/lib/calc-dep-flags.js')
const tasks = require('./arb-ideal-tasks.cjs')
const { releaseAge } = require('./arb-ideal-add.cjs')
const step = args => call('arb.idealInflate', args)
const rules = step(null)

const load = (arb, state, node, heading) => async () => {
  process.emit('log', 'silly', 'inflate', node.location)
  const { resolved, version, path, name, location, integrity } = node
  const use = choose(rules.useResolved, {
    resolved: () => resolved, noVersion: () => !version, file: () => resolved.startsWith(rules.file),
  })
  const id = use ? resolved : version
  const spec = resolve(name, id, dirname(path))
  const label = step(['task', `${location}`])
  arb.addTracker(label)
  try {
    const pkg = await state.manifest(spec, {
      ...arb.options, resolved, integrity, fullMetadata: false, before: releaseAge(arb, spec),
    })
    node.package = { ...pkg, _id: `${pkg.name}@${pkg.version}` }
  } catch (error) {
    if (String(error?.code).startsWith('EAPI')) {
      throw error
    }
    log.warn(heading, step(['failure', `${name}`, `${id}`]), error)
  }
  arb.finishTracker(label)
}

module.exports = async (arb, state) => {
  const { meta, inventory } = arb.idealTree
  const ancient = meta.ancientLockfile
  const legacy = choose(rules.legacy, {
    loaded: () => meta.loadedFromDisk, old: () => !(meta.originalLockfileVersion >= 2),
  })
  if (!choose(rules.start, {
    nonempty: () => inventory.size !== 0, ancient: () => ancient, legacy: () => legacy,
  })) {
    return
  }
  process.emit('time', 'start', rules.timer)
  const heading = step(['heading', !!ancient])
  if (choose(rules.warn, {
    ancient: () => ancient, default: () => !arb.options.lockfileVersion,
    latest: () => arb.options.lockfileVersion >= rules.default,
  })) {
    log.warn(heading, step(['notice', `${meta.type}`]))
  }
  arb.addTracker(rules.timer)
  const jobs = []
  for (const node of inventory.values()) {
    if (choose(rules.visit, {
      dependency: () => !node.isProjectRoot, installed: () => node.location.startsWith(rules.modules),
    })) {
      jobs.push(load(arb, state, node, heading))
    }
  }
  await tasks(jobs)
  reset(arb.idealTree)
  calculate(arb.idealTree)
  if (choose(rules.promote, {
    default: () => !arb.options.lockfileVersion, public: () => !meta.hiddenLockfile,
  })) {
    meta.originalLockfileVersion = rules.default
  }
  arb.finishTracker(rules.timer)
  process.emit('time', 'end', rules.timer)
}
