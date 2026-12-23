'use strict'

const inventory = require('../../arb-report-inventory.cjs')
const Calculator = require('../../arb-report-calculator.cjs')
const read = require('../../arb-report-request.cjs')
const populate = require('../../arb-report-graph.cjs')

class AuditReport extends Map {
  #omit
  error = null
  topVulns = new Map()

  static load (tree, opts) {
    return new AuditReport(tree, opts).run()
  }

  constructor (tree, opts = {}) {
    super()
    this.#omit = new Set(opts.omit || [])
    this.calculator = new Calculator(opts)
    this.options = opts
    this.tree = tree
    this.filterSet = opts.filterSet
  }

  async run () {
    return read(this, populate)
  }

  get auditReportVersion () {
    return inventory.version
  }

  toJSON () {
    return inventory.json(this)
  }

  isVulnerable (node) {
    return inventory.matches(this, node)
  }

  set () {
    throw new Error(inventory.message)
  }

  shouldAudit (node) {
    return inventory.take(this, node, this.#omit)
  }

  prepareBulkData () {
    return inventory.prepare(this)
  }
}

module.exports = AuditReport
