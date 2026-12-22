'use strict'

const { inspect } = require('node:util')
const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const { parse } = require('../../arb-spec.cjs')
const valid = require('./dep-valid.js')
const OverrideSet = require('./override-set.js')
const rules = call('arb.edge', null)

const reference = (name, pkg) => {
  for (const field of rules.references) {
    if (pkg[field]?.[name]) {
      return pkg[field][name]
    }
  }
}

const annotate = (result, name, applied, key, fieldName) => {
  if (applied) {
    const field = rules.repairs.find(f => applied[f]?.includes(name))
    if (field) {
      result[key] = { [fieldName]: applied[fieldName], field }
    }
  }
}

class ArboristEdge {
  constructor (edge) {
    this.name = edge.name
    this.spec = edge.spec
    this.type = edge.type
    const from = edge.from?.location
    const to = edge.to?.location
    const override = edge.overrides?.value
    if (from != null) {
      this.from = from
    }
    if (to) {
      this.to = to
    }
    if (edge.error) {
      this.error = edge.error
    }
    if (edge.peerConflicted) {
      this.peerConflicted = true
    }
    if (override) {
      this.overridden = override
    }
  }
}

class Edge {
  #accept
  #error
  #explanation = null
  #from
  #name
  #spec
  #to
  #type

  static types = Object.freeze(rules.types)
  static errors = Object.freeze(rules.errors)

  constructor (options) {
    const { type, name, spec, accept, from, overrides } = options
    const error = choose(rules.init, {
      spec: () => typeof spec === 'string',
      type: () => Edge.types.includes(type),
      workspace: () => type !== 'workspace' || parse(spec).type === 'directory',
      name: () => typeof name === 'string',
      from: () => from,
      accept: () => accept === undefined || typeof accept === 'string',
    })
    if (error) {
      if (error === 'invalid type') {
        throw new TypeError(`${error}: ${type}\n(valid types are: ${Edge.types.join(', ')})`)
      }
      throw new TypeError(error)
    }
    if (accept !== undefined) {
      this.#accept = accept || '*'
    }
    if (overrides !== undefined) {
      this.overrides = overrides
    }
    this.#name = name
    this.#type = type
    this.#spec = spec
    this.#from = from
    from.edgesOut.get(name)?.detach()
    from.addEdgeOut(this)
    this.reload(true)
    this.peerConflicted = false
  }

  satisfiedBy (node) {
    const test = spec => valid(node, spec, this.#accept, this.#from)
    const read = {
      sameName: () => node.name === this.#name,
      attached: () => this.#from,
      overridden: () => this.overrides?.keySpec,
      bundled: () => node.inDepBundle,
      effective: () => test(this.spec),
      original: () => test(this.rawSpec),
      excluded: () => test(this.overrides.keySpec),
    }
    const result = choose(rules.check, read)
    return typeof result === 'string' ? read[result]() : result
  }

  explain (seen = []) {
    if (!this.#explanation) {
      const out = { type: this.#type, name: this.#name, spec: this.spec }
      if (this.rawSpec !== this.spec) {
        out.rawSpec = this.rawSpec
        out.overridden = true
      }
      if (this.bundled) {
        out.bundled = this.bundled
      }
      if (this.error) {
        out.error = this.error
      }
      if (this.#from) {
        out.from = this.#from.explain(null, seen)
        annotate(out, this.#name, this.#from.packageExtensionsApplied, 'packageExtensions', 'selector')
        annotate(out, this.#name, this.#from.npmExtensionApplied, 'npmExtension', 'extensionPoint')
      }
      this.#explanation = out
    }
    return this.#explanation
  }

  get bundled () {
    return !!this.#from?.package?.bundleDependencies?.includes(this.#name)
  }

  get workspace () { return rules.kinds[this.#type].workspace }
  get prod () { return rules.kinds[this.#type].prod }
  get dev () { return rules.kinds[this.#type].dev }
  get optional () { return rules.kinds[this.#type].optional }
  get peer () { return rules.kinds[this.#type].peer }
  get type () { return this.#type }
  get name () { return this.#name }
  get rawSpec () { return this.#spec }

  get spec () {
    if (!this.overrides?.value || this.overrides.value === '*' || this.overrides.name !== this.#name) {
      return this.#spec
    }
    if (!this.overrides.value.startsWith('$')) {
      return this.overrides.value
    }
    const name = this.overrides.value.slice(1)
    const root = this.#from?.sourceReference
      ? this.#from?.sourceReference.root.package
      : this.#from?.root?.package
    const found = reference(name, root) || reference(name, this.#from?.package)
    if (found) {
      return found
    }
    throw new Error('Unable to resolve reference ' + this.overrides.value)
  }

  get accept () { return this.#accept }
  get valid () { return !this.error }
  get missing () { return this.error === 'MISSING' }
  get invalid () { return this.error === 'INVALID' }
  get peerLocal () { return this.error === 'PEER LOCAL' }

  get error () {
    if (!this.#error) {
      this.#error = choose(rules.error, {
        present: () => this.#to,
        optional: () => this.optional,
        localPeer: () => this.peer && this.#from === this.#to.parent && !this.#from?.isTop,
        valid: () => this.satisfiedBy(this.#to),
        conflict: () => this.overrides && this.#to.overrides && this.#to.edgesOut.size &&
          OverrideSet.doOverrideSetsConflict(this.overrides, this.#to.overrides),
      })
    }
    return this.#error === 'OK' ? null : this.#error
  }

  reload (hard = false) {
    this.#explanation = null
    let updated = false
    let prior, scope
    if (this.#from?.overrides) {
      scope = this.#from.overrides.getEdgeRule(this)
      if (scope && !scope.isEqual(this.overrides)) {
        updated = true
        prior = this.overrides
        this.overrides = scope
      }
    } else {
      delete this.overrides
    }
    const target = this.#from?.resolve(this.#name)
    const action = choose(rules.reload, {
      changed: () => target !== this.#to,
      hard: () => hard,
      propagate: () => updated && this.#to,
    })
    if (action === 'move') {
      if (this.#to) {
        this.#to.deleteEdgeIn(this)
      }
      this.#to = target
      this.#error = null
      if (this.#to) {
        this.#to.addEdgeIn(this)
      }
    } else if (action === 'reset') {
      this.#error = null
    } else if (action === 'propagate') {
      this.#to.updateOverridesEdgeInRemoved(prior)
      this.#to.updateOverridesEdgeInAdded(scope)
    }
  }

  detach () {
    this.#explanation = null
    if (this.#to) {
      this.#to.deleteEdgeIn(this)
    }
    this.#from?.edgesOut.delete(this.#name)
    this.#to = null
    this.#error = 'DETACHED'
    this.#from = null
  }

  get from () { return this.#from }
  get to () { return this.#to }

  toJSON () {
    return new ArboristEdge(this)
  }

  [inspect.custom] () {
    return this.toJSON()
  }
}

module.exports = Edge
