'use strict'

const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { directoryAt } = require('./arb-reify-path.cjs')
const { validate } = require('./arb-reify-link.cjs')
const { flatten } = require('./arb-reify-linked.cjs')
const install = require('./arb-reify-packages.cjs')
const sweep = require('./arb-reify-sweep.cjs')
const finish = require('./arb-reify-finish.cjs')
const rules = call('arb.reifyEntry', null)
const load = Symbol.for('loadTrees')
const diff = Symbol.for('diffTrees')
const save = Symbol.for('saveIdealTree')

// Capture the logical tree before the first await. Only the final step
// joins the report, allowing installation to proceed while it is pending.
const quick = async (arb, state, Report) => {
  if (!choose(rules.submit, { enabled: () => arb.options.audit !== false })) {
    arb.auditReport = null
    return
  }
  process.emit('time', 'start', rules.timer)
  const options = { ...arb.options }
  const tree = choose(rules.original, { stashed: () => state.logical })
    ? state.logical : arb.idealTree
  if (choose(rules.filter, { members: () => arb.options.workspaces.length })) {
    options.filterSet = arb.workspaceDependencySet(tree, arb.options.workspaces, arb.options.includeWorkspaceRoot)
  }
  arb.auditReport = Report.load(tree, options).then(value => {
    process.emit('time', 'end', rules.timer)
    return value
  })
}

const reify = async (arb, state, options, report) => {
  const linked = choose(rules.linked, {
    local: () => !arb.options.global,
    linked: () => (options.installStrategy || arb.options.installStrategy) === rules.strategy,
  })
  if (choose(rules.conflict, { only: () => arb.options.packageLockOnly, global: () => arb.options.global })) {
    throw Object.assign(new Error(rules.message), { code: rules.code })
  }
  state.omit = new Set(options.omit)
  arb.addTracker(rules.reify)
  process.emit('time', 'start', rules.reify)
  if (choose(rules.prepare, { install: () => !arb.options.packageLockOnly, write: () => !arb.options.dryRun })) {
    await directoryAt(arb.path, true, () => {})
    await validate(arb, state, resolve(arb.path, rules.modules))
  }
  await arb[load](options)
  const logical = arb.idealTree
  let isolated = null
  if (linked) {
    isolated = await arb.createIsolatedTree()
    arb.idealTree = isolated
    if (arb.actualTree) {
      state.linkedActual = flatten(isolated, arb.actualTree)
    }
    state.logical = logical
  }
  try {
    await arb[diff]()
    await install(arb, state, report)
    await sweep(arb, linked)
  } finally {
    if (linked) {
      arb.idealTree = logical
    }
    state.logical = null
    state.linkedActual = null
  }
  await arb[save](options)
  return finish(arb, linked, isolated)
}

module.exports = { quick, reify }
