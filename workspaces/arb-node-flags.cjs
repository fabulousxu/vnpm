'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.nodeFlags', null)

// Property descriptors are installed directly on Node.prototype. Keep
// the receiver, field access order and the live edge objects in JS.
module.exports = class NodeFlags {
  get hasInstallScript () {
    const { hasInstallScript, scripts } = this.package
    const { install, preinstall, postinstall } = scripts || {}
    return choose(rules.scripts, {
      declared: () => hasInstallScript, install: () => install,
      preinstall: () => preinstall, postinstall: () => postinstall,
    })
  }

  shouldOmit (omitSet) {
    let top
    let last = false
    const omit = choose(rules.omit, {
      nonempty: () => omitSet.size,
      project: () => (top = this.top).isProjectRoot,
      workspace: () => top.isWorkspace,
      peer: () => this.peer, dev: () => this.dev, optional: () => this.optional,
      devOptional: () => (last = this.devOptional),
      hasPeer: () => omitSet.has('peer'), hasDev: () => omitSet.has('dev'),
      hasOptional: () => omitSet.has('optional'),
    })
    // A falsey final operand (including null or undefined) is returned verbatim.
    return omit || (last && false)
  }

  get isRoot () {
    return this === this.root
  }

  get isProjectRoot () {
    return choose(rules.project, { root: () => this === this.root, target: () => this === this.root.target })
  }

  get isWorkspace () {
    let entry
    const result = choose(rules.workspace, {
      project: () => this.isProjectRoot,
      edge: () => {
        const { type, to } = this.root.edgesOut.get(this.packageName) || {}
        entry = to
        return type === 'workspace'
      },
      to: () => entry, target: () => entry.target === this, self: () => entry === this,
    })
    return result === 'absent' ? entry : result === 'yes'
  }

  resetDepFlags () {
    for (const [key, value] of rules.on) {
      this[key] = value
    }
  }

  unsetDepFlags () {
    for (const [key, value] of rules.off) {
      this[key] = value
    }
  }
}
