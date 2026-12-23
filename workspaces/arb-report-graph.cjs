'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const Item = require('./arborist/lib/vuln.js')
const choice = require('./arb-report-choice.cjs')
const plan = args => call('arb.reportGraph', args)
const rules = plan(null)

const parent = (report, item, dep, spec) => {
  item.fixAvailable = choice.fix(item, spec, report.options)
  if (choose(rules.track, { normal: () => item.fixAvailable === true }) === 'retain') {
    report.topVulns.set(item.name, item)
    item.topNodes.add(dep)
  } else {
    item.fixBlockedByReleaseAge = choice.window(item, spec, report.options)
  }
}

const expand = async (report, queue, item, entry, name) => {
  const pending = []
  for (const node of report.tree.inventory.query(rules.index, name)) {
    if (!choose(rules.expand, {
      include: () => report.shouldAudit(node), match: () => entry.testVersion(node.version),
      fresh: () => !item.nodes.has(node),
    })) {
      continue
    }
    item.nodes.add(node)
    for (const { from, spec } of node.edgesIn) {
      if (choose(rules.top, { parent: () => from.isTop, new: () => !item.topNodes.has(from) })) {
        parent(report, item, from, spec)
      } else {
        const result = report.calculator.calculate(from.packageName, entry)
        pending.push(result.then(meta => {
          if (meta.testVersion(from.version, spec)) {
            queue.add(meta)
          }
        }))
      }
    }
  }
  await Promise.all(pending)
}

const trim = item => {
  for (const entry of item.advisories) {
    if (![...item.nodes].some(node => entry.testVersion(node.version))) {
      item.deleteAdvisory(entry)
    }
  }
}

// Seed order comes from the response. The second wave extends the live
// Set in completion order. Links are established only after all trimming.
module.exports = async report => {
  const initial = []
  for (const [name, entries] of Object.entries(report.report)) {
    for (const entry of entries) {
      initial.push(report.calculator.calculate(name, entry))
    }
  }
  const queue = new Set(await Promise.all(initial))
  const seen = new Set()
  for (const entry of queue) {
    const { name, range } = entry
    const key = plan([`${name}`, `${range}`])
    const item = report.get(name) || new Item({ name, advisory: entry })
    if (report.has(name)) {
      item.addAdvisory(entry)
    }
    Map.prototype.set.call(report, name, item)
    if (!seen.has(key)) {
      await expand(report, queue, item, entry, name)
      seen.add(key)
    }
    if (choose(rules.close, { empty: () => report.get(name).nodes.size === 0 }) === 'drop') {
      report.delete(name)
    } else {
      trim(item)
    }
  }
  for (const item of report.values()) {
    for (const entry of item.advisories) {
      if (entry.type === rules.indirect) {
        item.addVia(report.get(entry.dependency))
      }
    }
  }
}
