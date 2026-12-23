'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { parse } = require('./arb-spec.cjs')
const rules = call('arb.idealSettings', null)

const check = (name, update) => {
  const spec = parse(name)
  call('arb.idealSettings', [update, spec.raw, spec.name])
}

const normalize = value => choose(rules.blank, {
  falsy: () => !value, empty: () => value.length === 0,
}) ? null : value

const updates = value => {
  const kind = choose(rules.updateKind, {
    all: () => value === true, array: () => Array.isArray(value),
  })
  if (kind === 'all') {
    return { all: true }
  }
  if (kind === 'names') {
    return { names: value }
  }
  return value || {}
}

// Keep caller-owned arrays and objects live. In particular the update
// symbols have already been published if a remove request fails to parse.
module.exports = (arb, state, supplied) => {
  const options = { ...arb.options, ...supplied }
  options.add = normalize(options.add)
  options.rm = normalize(options.rm)
  process.emit('time', 'start', rules.timer)
  if (choose(rules.globalError, {
    noAdd: () => !options.add, noRemove: () => !options.rm,
    noUpdate: () => !options.update, global: () => arb.options.global,
  })) {
    throw new Error(rules.message)
  }
  const update = updates(options.update)
  if (choose(rules.reset, {
    all: () => update.all, missing: () => !Array.isArray(update.names),
  })) {
    update.names = []
  }
  state.complete = !!options.complete
  state.preferDedupe = !!options.preferDedupe
  for (const name of update.names) {
    check(name, true)
  }
  arb[Symbol.for('updateNames')] = update.names
  arb[Symbol.for('updateAll')] = update.all
  for (const name of options.rm || []) {
    check(name, false)
  }
  state.prune = options.prune !== false
  state.requestedTreeMutation = state.mutateTree = choose(rules.mutate, {
    add: () => options.add, remove: () => options.rm,
    all: () => update.all, named: () => update.names.length,
  })
  return options
}
