'use strict'

const follow = require('./arb-decision.cjs')
const { call, problem } = require('./bridge.cjs')

// Keep the live graph and its cycles in the caller. A bundle can be
// installed in several locations, but only the first visit to a target
// descends into its edges. Iterate the stack in walker order.
module.exports = async root => {
  const plan = await call('pack.tree', null)
  const entries = []
  const seen = new Set()
  const stack = []

  function * children (node) {
    const groups = node.isProjectRoot ? plan.project : plan.dependency
    const pkg = node.package
    for (const [field, keys] of groups) {
      const values = pkg[field]
      const names = keys ? Object.keys(values || {}) : values || []
      for (const name of names) {
        let edge
        let child
        if (follow(plan.rule, {
          edge: () => (edge = node.edgesOut.get(name)),
          peer: () => edge.peer,
          dev: () => edge.dev,
          child: () => (child = node.edgesOut.get(name).to),
        })) {
          yield [name, child]
        }
      }
    }
  }

  const describe = node => {
    const pkg = node.package
    if (!pkg || typeof pkg !== 'object') {
      throw problem('ENOTSUP', 'Expected a package in the caller-supplied inventory')
    }
    const fields = Object.fromEntries(plan.fields.map(key => [key, pkg[key]]))
    if (!seen.has(node)) {
      seen.add(node)
      stack.push(children(node))
    }
    return [fields, Boolean(node.workspaces), Boolean(node.isProjectRoot)]
  }

  const selected = describe(root)
  while (stack.length) {
    const next = stack.at(-1).next()
    if (next.done) {
      stack.pop()
      continue
    }
    const [name, child] = next.value
    const { path, target, isLink } = child
    entries.push([name, path, isLink ? target.path : path, Boolean(isLink), describe(target)])
  }
  return [selected, entries]
}
