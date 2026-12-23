'use strict'

// Consume an already available report. No report is fetched by this phase.
const { log } = require('./log.cjs')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { dependents } = require('./arb-ideal-updates.cjs')
const { add } = require('./arb-ideal-add.cjs')
const step = args => call('arb.idealReport', args)
const rules = step(null)

const active = arb => choose(rules.active, {
  report: () => arb.auditReport, entries: () => arb.auditReport.size > 0,
})

const avoid = (arb, name) => {
  const item = arb.auditReport && arb.auditReport.get(name)
  return item ? item.range : null
}

const queue = async (arb, state, options) => {
  for (const entry of arb.auditReport.values()) {
    if (entry.fixBlockedByReleaseAge) {
      const { version, before } = entry.fixBlockedByReleaseAge
      const cutoff = new Date(before).toISOString().slice(0, 10)
      log.warn(...step(['age', `${entry.name}`, `${entry.name}`, `${version}`, cutoff,
        `${entry.name}`, `${entry.name}`]))
    }
    for (const node of entry.nodes) {
      const owner = node.getBundler()
      if (owner) {
        log.warn(...step(['bundle', `${node.name}`, `${node.version}`, `${node.location}`,
          `${owner.name}`, `${owner.version}`, `${owner.location}`, `${owner.name}`]))
      } else {
        dependents(arb, state, node)
      }
    }
  }

  if (!choose(rules.top, {
    force: () => arb.options.force, report: () => arb.auditReport, top: () => arb.auditReport.topVulns.size,
  })) {
    return
  }
  options.add = options.add || []
  options.rm = options.rm || []
  const changed = new Set()
  for (const [name, entry] of arb.auditReport.topVulns.entries()) {
    const { simpleRange, topNodes, fixAvailable } = entry
    for (const node of topNodes) {
      const action = choose(rules.action, {
        outside: () => !node.isProjectRoot, notWorkspace: () => !node.isWorkspace,
        available: () => fixAvailable,
      })
      if (action === 'manual') {
        log.warn(...step([action, `${node.location}`, `${name}`, `${simpleRange}`, `${node.location}`]))
      } else if (action === 'unavailable') {
        log.warn(...step([action, `${name}`, `${simpleRange}`]))
      } else {
        const { isSemVerMajor, version, name: pkg } = fixAvailable
        const [heading, message, spec] = step([action, `${pkg}`, `${version}`, !!isSemVerMajor])
        log.warn(heading, message)
        await add(arb, state, node, { add: [spec] })
        changed.add(node)
      }
    }
  }
  for (const node of changed) {
    node.package = node.package
  }
}

module.exports = { active, avoid, queue }
