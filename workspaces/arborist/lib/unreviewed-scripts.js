'use strict'

const { call } = require('../../arb-script-client.cjs')
const choose = require('../../arb-decision.cjs')
const allowed = require('./script-allowed.js')
const enumerate = require('./install-scripts.js')
const rules = call('arb.review', null)

const collectUnreviewedScripts = async ({
  tree, policy, ignoreScripts = false, dangerouslyAllowAllScripts = false,
  includeWhenIgnored = false, skipExtraneous = false,
} = {}) => {
  const pending = []
  if (choose(rules.stop, {
    ignored: () => ignoreScripts, omit: () => !includeWhenIgnored,
    bypass: () => dangerouslyAllowAllScripts, missing: () => !tree?.inventory,
  })) {
    return pending
  }

  // Keep live nodes and iteration order. Reading one manifest can affect
  // which entry the inventory iterator will return on its next step.
  for (const node of tree.inventory.values()) {
    if (choose(rules.exclude, {
      root: () => node.isProjectRoot, workspace: () => node.isWorkspace, link: () => node.isLink,
      bundled: () => node.inBundle, inert: () => node.inert, skip: () => skipExtraneous,
      extraneous: () => node.extraneous, parentless: () => !node.parent, unlinked: () => node.linksIn?.size === 0,
    })) {
      continue
    }
    if (typeof allowed(node, policy || null) === 'boolean') {
      continue
    }
    const scripts = await enumerate(node)
    if (Object.keys(scripts).length) {
      pending.push({ node, scripts })
    }
  }
  return pending
}

const strictAllowScriptsError = (unreviewed, { remediation } = {}) => {
  const rows = unreviewed.map(({ node, scripts }) => {
    const events = Object.entries(scripts).map(([event, body]) => [event, `${body}`])
    const name = node.package?.name || node.name
    const version = node.package?.version
    return [`${name}`, version ? `@${version}` : '', events]
  })
  const message = call('arb.review', [`${unreviewed.length}`, rows, `${remediation}`])
  return Object.assign(new Error(message), { code: rules.code })
}

module.exports = { collectUnreviewedScripts, strictAllowScriptsError }
