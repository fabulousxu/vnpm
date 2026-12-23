'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { log } = require('./log.cjs')
const { checkEngine, checkPlatform } = require('./arb-install-checks.cjs')
const optionalSet = require('./arborist/lib/optional-set.js')
const rules = call('arb.idealChecks', null)

const disable = failed => {
  for (const node of optionalSet(failed)) {
    node.inert = true
  }
}

const internal = new Set(['EAPIPROCESS', 'EAPIPROTOCOL', 'EAPISIZE', 'EAPIMETHOD'])
const failed = (node, error, optional, strict) => {
  const action = choose(rules.failure, {
    internal: () => internal.has(error?.code), optional: () => optional, strict: () => strict,
  })
  if (action === 'stop') {
    throw error
  }
  if (action === 'disable') {
    disable(node)
  } else {
    log.warn(error.code, error.message, {
      package: error.pkgid, required: error.required, current: error.current,
    })
  }
}

const check = arb => {
  const { engineStrict, npmVersion, nodeVersion, omit = [], cpu, os, libc } = arb.options
  const omitted = new Set(omit)
  for (const node of arb.idealTree.inventory.values()) {
    const facts = {
      optional: () => node.optional, omit: () => node.shouldOmit(omitted), inert: () => node.inert,
      root: () => node.isRoot, devEngines: () => node.package.devEngines,
    }
    if (choose(rules.required, facts)) {
      try {
        if (!choose(rules.dev, facts)) {
          checkEngine(node.package, npmVersion, nodeVersion, arb.options.force)
        }
      } catch (error) {
        failed(node, error, false, engineStrict)
      }
      checkPlatform(node.package, arb.options.force)
    }
    // Read the flag again after the first check. A warning handler may
    // have changed the graph or this node's effective dependency flags.
    if (choose(rules.active, facts)) {
      try {
        checkEngine(node.package, npmVersion, nodeVersion, false)
        checkPlatform(node.package, false, { cpu, os, libc })
      } catch (error) {
        failed(node, error, true, engineStrict)
      }
    }
  }
}

module.exports = { check, disable }
