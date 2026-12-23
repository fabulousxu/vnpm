'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const plan = request => call('arb.reportInventory', request)
const rules = plan(null)

const skip = report => choose(rules.skip, {
  disabled: () => report.options.audit === false, offline: () => report.options.offline === true,
  alone: () => report.tree.inventory.size === 1,
})

const take = (report, node, omit) => choose(rules.take, {
  version: () => node.version, nonroot: () => !node.isRoot, ordinary: () => !node.isLink,
  unlinked: () => !(node.linksIn?.size > 0),
  filter: () => report.filterSet, nonempty: () => report.filterSet?.size !== 0,
  member: () => report.filterSet?.has(node),
  all: () => omit.size === 0, kept: () => !node.shouldOmit(omit),
})

const prepare = report => {
  const data = {}
  for (const name of report.tree.inventory.query(rules.index)) {
    const values = []
    for (const node of report.tree.inventory.query(rules.index, name)) {
      if (report.shouldAudit(node)) {
        values.push(node.version)
      }
    }
    if (values.length) {
      // Non-string custom getters can expose references that cannot
      // cross the JSON boundary. Preserve SameValueZero in that case.
      data[name] = values.every(v => typeof v === 'string')
        ? plan(['versions', values]) : [...new Set(values)]
    }
  }
  return data
}

const matches = (report, node) => {
  const item = report.get(node.packageName)
  return choose(rules.affected, { known: () => item, matches: () => item.isVulnerable(node) })
}

const json = report => {
  const output = structuredClone(rules.empty)
  output.auditReportVersion = report.auditReportVersion
  const counts = output.metadata.vulnerabilities
  counts.total = report.size
  const size = report.tree.inventory.size
  const rows = []
  for (const node of report.tree.inventory.values()) {
    rows.push(rules.fields.map(field => !!node[field]))
  }
  output.metadata.dependencies = plan(['counts', size, rows])
  const entries = []
  for (const [name, item] of report.entries()) {
    entries.push([name, item.toJSON()])
    counts[item.severity]++
  }
  for (const [name, value] of entries.sort(([a], [b]) => a.localeCompare(b, 'en'))) {
    output.vulnerabilities[name] = value
  }
  return output
}

module.exports = { take, prepare, skip, matches, json, version: rules.empty.auditReportVersion, message: rules.set }
