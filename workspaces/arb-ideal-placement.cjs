'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const PlaceDep = require('./arborist/lib/place-dep.js')
const { OK, REPLACE, CONFLICT } = require('./arborist/lib/can-place-dep.js')
const debug = require('./arborist/lib/debug.js')
const fromPath = require('./arborist/lib/from-path.js')
const { resolve } = require('./arb-spec.cjs')
const { fetch } = require('./arb-ideal-manifest.cjs')
const { problems } = require('./arb-ideal-problems.cjs')
const run = require('./arb-ideal-tasks.cjs')
const rules = call('arb.idealPlacement', null)

const broken = (valid, conflict) => choose(rules.broken, {
  invalid: () => !valid, clear: () => !conflict,
})

const requeue = (arb, state, from) => {
  const action = choose(rules.incoming, {
    seen: () => state.depsSeen.has(from), saving: () => arb.options.save,
    readOnly: () => arb.options.save === false, requested: () => state.requestedTreeMutation,
    absent: () => !state.depsSeen.has(from),
  })
  if (action === 'retry') {
    state.depsSeen.delete(from)
    state.depsQueue.push(from)
  } else if (action === 'add') {
    arb.addTracker(rules.tracker, from.name, from.location)
    state.depsQueue.push(from)
  }
}

const visit = (arb, state, trial, jobs) => {
  const { placed, edge, canPlace } = trial
  if (!placed) {
    return
  }
  if (placed.errors.length) {
    state.loadFailures.add(placed)
  }
  state.mutateTree = true
  if (canPlace.canPlaceSelf === OK) {
    for (const input of placed.edgesIn) {
      if (input !== edge) {
        const { from, valid, peerConflicted } = input
        if (broken(valid, peerConflicted)) {
          requeue(arb, state, from)
        }
      }
    }
  } else if (canPlace.canPlaceSelf === REPLACE) {
    for (const input of placed.edgesIn) {
      if (input !== edge && broken(input.valid, input.peerConflicted)) {
        state.depsSeen.delete(input.from)
        state.depsQueue.push(input.from)
      }
    }
  }
  if (canPlace.canPlaceSelf === CONFLICT) {
    debug(() => { throw Object.assign(new Error(rules.conflict), { placeDep: trial }) })
    return
  }
  state.depsQueue.push(placed)
  for (const dep of trial.needEvaluation) {
    state.depsSeen.delete(dep)
    state.depsQueue.push(dep)
  }
  for (const e of problems(arb, state, placed)) {
    jobs.push(() => fetch(arb, state, resolve(e.name, e.spec, fromPath(placed, e)), e).catch(error => {
      if (String(error?.code).startsWith('EAPI')) {
        throw error
      }
      // This is only a speculative read. Resolution retries the edge and
      // records a real failure on its node if the request still fails.
      return null
    }))
  }
}

const enqueue = (arb, state, root, jobs) => {
  const seen = new Set()
  const stack = [root]
  while (stack.length) {
    const trial = stack.pop()
    if (!seen.has(trial)) {
      seen.add(trial)
      visit(arb, state, trial, jobs)
      for (const child of trial.children) {
        stack.push(child)
      }
    }
  }
}

const place = async (arb, state, node, tasks) => {
  const jobs = []
  for (const { edge, dep } of tasks) {
    const trial = new PlaceDep({
      edge, dep, auditReport: arb.auditReport, explicitRequest: state.requests.has(edge),
      force: arb.options.force, installLinks: arb.installLinks, installStrategy: state.strategy,
      legacyPeerDeps: arb.legacyPeerDeps, preferDedupe: state.preferDedupe,
      strictPeerDeps: state.strictPeerDeps, updateNames: arb[Symbol.for('updateNames')],
    })
    enqueue(arb, state, trial, jobs)
  }
  for (const { to } of node.edgesOut.values()) {
    if (choose(rules.link, { present: () => to, link: () => to.isLink, target: () => to.target })) {
      state.linkNodes.add(to)
    }
  }
  await run(jobs)
}

module.exports = { enqueue, place }
