'use strict'

const { log } = require('../../log.cjs')
const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const rules = call('arb.dependencies', null)
const saveTypeMap = new Map(rules.rows)
const actions = new Map(rules.rows.map(([tag, , edits]) => [tag, edits]))
const compare = new Intl.Collator('en').compare

const hasSubKey = (pkg, field, name) => pkg[field] && Object.hasOwn(pkg[field], name)

// The exported Map is live. Honor changes to its order and field names.
const infer = (pkg, name) => {
  for (const tag of saveTypeMap.keys()) {
    if (hasSubKey(pkg, saveTypeMap.get(tag), name)) {
      const peer = choose(rules.infer, {
        peerOptional: () => tag === rules.maybe,
        hasMeta: () => hasSubKey(pkg, 'peerDependenciesMeta', name),
        optional: () => pkg.peerDependenciesMeta[name].optional,
      })
      return peer ? rules.peer : tag
    }
  }
  return rules.default
}

const drop = (pkg, field, name) => {
  delete pkg[field][name]
  if (!Object.keys(pkg[field]).length) {
    delete pkg[field]
  }
}

const remove = (pkg, field, name, replace) => {
  if (!hasSubKey(pkg, field, name)) {
    return
  }
  if (replace) {
    log.warn('idealTree', call('arb.dependencies', ['warning', field, replace, String(name)]))
  }
  // The metadata table is inspected after the dependency has been removed.
  delete pkg[field][name]
  if (field === 'peerDependencies' && pkg.peerDependenciesMeta) {
    drop(pkg, 'peerDependenciesMeta', name)
  }
  if (!Object.keys(pkg[field]).length) {
    delete pkg[field]
  }
}

// New entries are data properties. Do not mutate inherited metadata.
const set = (obj, name, value) => {
  if (Object.hasOwn(obj, name)) {
    obj[name] = value
  } else {
    Object.defineProperty(obj, name, { value, writable: true, enumerable: true, configurable: true })
  }
}

const mark = (pkg, name, optional) => {
  const table = pkg.peerDependenciesMeta || {}
  const existing = Object.hasOwn(table, name) && table[name]
  if (optional) {
    set(table, name, existing || {})
    table[name].optional = true
    pkg.peerDependenciesMeta = table
  } else if (existing && existing.optional) {
    existing.optional = false
  }
  if (pkg.devDependencies && pkg.devDependencies[name] !== undefined) {
    set(pkg.devDependencies, name, pkg.peerDependencies[name])
  }
}

const add = ({ pkg, add, saveBundle, saveType }) => {
  for (const { name, rawSpec } of add) {
    const tag = saveType || infer(pkg, name)
    const step = actions.get(tag) || rules.unknown
    for (const old of step.drop) {
      remove(pkg, old, name, step.replace)
    }
    const field = saveTypeMap.get(tag)
    pkg[field] = pkg[field] || {}
    if (choose(rules.assign, { wildcard: () => rawSpec === '*', defined: () => pkg[field][name] !== undefined })) {
      set(pkg[field], name, rawSpec)
    }
    if (step.mirror) {
      pkg.dependencies = pkg.dependencies || {}
      set(pkg.dependencies, name, pkg.optionalDependencies[name])
    }
    if (step.peer) {
      mark(pkg, name, step.optional)
    }
    if (saveBundle && step.bundle) {
      const all = new Set(pkg.bundleDependencies || [])
      all.add(name)
      pkg.bundleDependencies = [...all].sort(compare)
    }
  }
  return pkg
}

const rm = (pkg, names) => {
  for (const field of new Set(saveTypeMap.values())) {
    for (const name of names) {
      remove(pkg, field, name)
    }
  }
  if (pkg.bundleDependencies) {
    pkg.bundleDependencies = pkg.bundleDependencies.filter(name => !names.includes(name))
    if (!pkg.bundleDependencies.length) {
      delete pkg.bundleDependencies
    }
  }
  return pkg
}

module.exports = { add, rm, saveTypeMap, hasSubKey }
