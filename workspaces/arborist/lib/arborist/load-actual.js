'use strict'

const { call } = require('../../../arb-client.cjs')
const choose = require('../../../arb-decision.cjs')
const Scan = require('../../../arb-actual-scan.cjs')
const project = require('../../../arb-actual-project.cjs')
const Shrinkwrap = require('../shrinkwrap.js')
const calcDepFlags = require('../calc-dep-flags.js')
const treeCheck = require('../tree-check.js')
const rules = call('arb.actual', null)
const all = () => true

module.exports = Base => class ActualLoader extends Base {
  #pending

  // Callers share even a rejected read. Publish the concrete tree only
  // after resolving dependencies, flags, overrides and consistency checks.
  async loadActual (options = {}) {
    if (this.actualTree) {
      return this.actualTree
    }
    if (!this.#pending) {
      const opts = { ...this.options, ...options }
      this.#pending = this.#load(opts).then(tree => {
        if (!opts.root) {
          for (const node of tree.inventory.values()) {
            node.extraneous = true
          }
        }
        calcDepFlags(tree, !opts.root)
        project.reapply(tree)
        this.actualTree = treeCheck(tree)
        return this.actualTree
      })
    }
    return this.#pending
  }

  async #load ({ global, filter = all, root = null, transplantFilter = all,
    ignoreMissing = false, forceActual = false }) {
    const scan = new Scan(this, filter)
    const real = await scan.real(this.path)
    let tree
    let cached = false
    if (global) {
      const params = { path: this.path, realpath: real, pkg: {}, global, loadOverrides: true }
      tree = real === this.path ? scan.node(params) : await scan.link(params)
    } else {
      tree = await scan.read({ path: this.path, real, loadOverrides: true })
      tree.assertRootOverrides()
      if (choose(rules.hidden, { local: () => !global, allowed: () => !forceActual })) {
        const meta = await Shrinkwrap.load({
          path: tree.path, hiddenLockfile: true, resolveOptions: this.options,
        })
        if (meta.loadedFromDisk) {
          tree.meta = meta
          // A private instance keeps the public virtualTree untouched.
          await new this.constructor({ ...this.options }).loadVirtual({ root: tree })
          cached = true
        }
      }
      if (!cached) {
        tree.meta = await Shrinkwrap.load({
          path: tree.path, lockfileVersion: this.options.lockfileVersion, resolveOptions: this.options,
        })
      }
    }
    const steps = call('arb.actual', ['steps', !!global, !!ignoreMissing, cached])
    for (const action of steps) {
      switch (action) {
        case 'scan': await scan.walk(tree); break
        case 'map': await this[Symbol.for('setWorkspaces')](tree); break
        case 'targets': await scan.targets(tree); break
        case 'synthesize': project.synthesize(tree, this.options); break
        case 'module': await project.transform(tree, this.options); break
        case 'package': project.extend(tree); break
        case 'find': await scan.find(tree); break
        case 'parent': scan.attach(); break
        case 'transplant': tree = project.transplant(tree, root, n => transplantFilter.call(this, n)); break
        case 'dependencies': project.dependencies(tree); break
      }
    }
    return tree
  }
}
