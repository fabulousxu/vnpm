'use strict'

const inventory = require('../../arb-report-inventory.cjs')

class AuditReport extends Map {
  #omit
  error = null
  topVulns = new Map()

  constructor (tree, opts = {}) {
    super()
    this.#omit = new Set(opts.omit || [])
    this.options = opts
    this.tree = tree
    this.filterSet = opts.filterSet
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
