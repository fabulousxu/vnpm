'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const inventory = require('./arb-report-inventory.cjs')
const { send } = require('./registry.cjs')
const rules = call('arb.reportRequest', null)

const read = async (report, request) => {
  if (inventory.skip(report)) {
    return null
  }
  process.emit('time', 'start', rules.request)
  try {
    const body = report.prepareBulkData()
    process.emit('log', 'silly', rules.scope, rules.body, body)
    if (!choose(rules.send, { items: () => Object.keys(body).length })) {
      return null
    }
    const options = { ...report.options }
    let registry
    const field = choose(rules.address, { configured: () => (registry = report.options.auditRegistry) })
    options.registry = field === 'auditRegistry' ? registry : report.options.registry
    const response = await request(rules.path, { ...options, method: rules.method, gzip: rules.gzip, body })
    return await response.json()
  } catch (error) {
    process.emit('log', 'verbose', rules.failure, error)
    process.emit('log', 'silly', rules.failure, String(error.body))
    report.error = error
    return null
  } finally {
    process.emit('time', 'end', rules.request)
  }
}

module.exports = async (report, initialize, request = send) => {
  report.report = await read(report, request)
  process.emit('log', 'silly', rules.received, report.report)
  if (choose(rules.populate, { present: () => report.report })) {
    process.emit('time', 'start', rules.init)
    await initialize(report)
    process.emit('time', 'end', rules.init)
  }
  return report
}
