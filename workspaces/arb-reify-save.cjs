'use strict'

const { constants } = require('node:fs')
const { readFile } = require('node:fs/promises')
const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const { resolve: spec } = require('./arb-spec.cjs')
const choose = require('./arb-decision.cjs')
const { parse } = require('./arb-lock-document.cjs')
const { observe, publish } = require('./document.cjs')
const { saveTypeMap, hasSubKey } = require('./arborist/lib/add-rm-pkg-deps.js')
const relpath = require('./arborist/lib/relpath.js')
const rules = call('arb.reifySave', null)
const step = (...args) => call('arb.reifySave', args)
const all = Symbol.for('updateAll')
const names = Symbol.for('updateNames')
const additions = Symbol.for('resolvedAdd')
const indent = Symbol.for('indent')
const newline = Symbol.for('newline')

const pinned = node => {
  for (const edge of node.edgesIn) {
    let raw, version
    try {
      raw = edge.spec
      version = node.version
    } catch {
      // A detached override reference has no comparable range.
      continue
    }
    if (typeof raw === 'string' && typeof version === 'string' && step('exact', raw, version)) {
      return true
    }
  }
  return false
}

const updates = (arb, filter) => {
  const pending = []
  const direct = node => choose(rules.direct, {
    notRoot: () => !node.isRoot, parent: () => node.resolveParent, atRoot: () => node.resolveParent.isRoot,
    named: () => !filter || filter.includes(node.name), mutable: () => !pinned(node),
  })
  for (const node of arb.idealTree.inventory.filter(direct)) {
    for (const edge of node.edgesIn) {
      pending.push({ name: node.name, tree: edge.from.target })
    }
  }
  return pending
}

const replacement = (arb, tree, edge, child, name, req, local) => {
  const origin = choose(rules.source, {
    registry: () => req.registry, hosted: () => req.hosted,
    https: () => req.hosted.https && (req.hosted.auth || req.hosted.default === 'https'),
    local: () => local, workspace: () => edge.type === 'workspace',
  })
  const options = { noCommittish: false }
  switch (origin) {
    case 'registry': {
      const target = req.subSpec || req
      const version = child.version
      return step('registry', version ? String(arb.options.savePrefix) : '', version || '',
        target.rawSpec, name, String(child.packageName), target.type === 'range')
    }
    case 'version': {
      const version = edge.to.target.version
      return step('preferred', version ? String(arb.options.savePrefix) : '', version || '')
    }
    case 'https': return 'git+' + req.hosted.https(options)
    case 'shortcut': return req.hosted.shortcut(options)
    case 'file': return 'file:' + relpath(tree.realpath, req.fetchSpec.replace(/^file:/, ''))
    default: return req.saveSpec
  }
}

const assign = (pkg, name, value, options, local) => {
  const { steps } = choose(rules.assignment, { typed: () => options.saveType })
  let remembered = false
  for (const action of steps) {
    const key = action.field ?? saveTypeMap.get(options.saveType)
    if (!choose(rules[action.condition], {
      prod: () => options.saveType === 'prod', optional: () => pkg[key],
      declared: () => hasSubKey(pkg, key, name), primary: () => !remembered, local: () => local,
      disjoint: () => !step('intersects', value, pkg[key][name]),
    })) {
      continue
    }
    if (action.erase) {
      delete pkg[key][name]
    } else {
      pkg[key][name] = value
    }
    if (action.remember) {
      remembered = true
    }
  }
}

const changes = (arb, options) => {
  const edited = new Set()
  const apply = requests => {
    for (const { name, tree } of requests) {
      const edge = tree.edgesOut.get(name)
      const pkg = tree.package
      const req = spec(name, edge.spec, tree.realpath)
      const child = edge.to
      if (!choose(rules.edit, { present: () => child, top: () => tree.isTop })) {
        continue
      }
      const local = req.type === 'directory' || req.type === 'file'
      const value = replacement(arb, tree, edge, child, name, req, local)
      assign(pkg, name, value, options, local)
      edited.add(tree)
    }
  }
  const read = {
    all: () => arb[all],
    added: () => arb[additions].length,
    named: () => arb[names].length,
  }
  const actions = {
    all: () => apply(updates(arb)),
    added: () => apply(arb[additions]),
    named: () => apply(updates(arb, arb[names])),
    explicit: () => {
      for (const { from } of arb.explicitRequests) {
        edited.add(from)
      }
    },
  }
  // Each action can mutate the objects consulted by the next guard.
  for (const guard of choose(rules.requests, read).steps) {
    const action = choose(guard, read)
    if (action !== null) {
      actions[action]()
    }
  }
  return edited
}

// Project only the dependency groups across the wire. Keep unrelated fields,
// including their numbers and insertion order, in the original JS document.
const groups = obj => Object.fromEntries(rules.groups.map(key => [key, obj[key]]))
// Consult ICU only for the names projected to the dependency groups.
// Equivalent spellings receive the same rank; Lean keeps their insertion order.
const orderedManifest = (before, pkg) => {
  const names = rules.groups.flatMap(key => Object.keys(pkg[key] || {}))
  if (!names.some(name => /[^\x20-\x7e]/.test(name))) {
    return step('manifest', before, pkg)
  }
  const compare = new Intl.Collator('en').compare
  const ids = names.map((_, i) => i).sort((a, b) => compare(names[a], names[b]))
  const rows = []
  let rank = 0
  for (let i = 0; i < ids.length; i++) {
    if (i && compare(names[ids[i - 1]], names[ids[i]])) {
      rank++
    }
    rows[ids[i]] = [0, 0, rank]
  }
  return step('manifest', before, pkg, rows)
}

const write = async tree => {
  tree.package = tree.package
  const file = resolve(tree.path, 'package.json')
  const info = await observe(file)
  const create = call('arb.lockSave', ['target', info && [info.isFile(), info.nlink === 1n]])
  let raw = ''
  let original = {}
  if (!create) {
    raw = await readFile(file, { encoding: 'utf8', flag: constants.O_NOFOLLOW | constants.O_NONBLOCK })
    try {
      original = parse(raw)
    } catch (error) {
      if (error.code === 'EJSONPARSE') {
        error.message = 'Invalid package.json: ' + error
      }
      throw error
    }
    if (!original) {
      throw new Error('Can not update without content.  Please `load` or `create`')
    }
  }
  const pkg = tree.package
  const fields = Object.fromEntries(rules.readFields.map(key => [key, pkg[key]]))
  const result = { ...original }
  const next = orderedManifest(groups(original), groups(fields))
  for (const key of rules.groups) {
    if (Object.hasOwn(next, key)) {
      result[key] = next[key]
    } else {
      delete result[key]
    }
  }
  for (const key of rules.extras) {
    result[key] = fields[key]
  }
  const format = original[indent] ?? rules.indent
  const data = (JSON.stringify(result, null, format) + '\n').replace(/\n/g, original[newline] ?? '\n')
  if (data.trim() !== raw.trim()) {
    await publish(file, info, create, data)
  }
}

module.exports = async (arb, options) => {
  const save = options.save !== false
  const updated = arb[all] || arb[names].length
  if (!choose(rules.proceed, {
    requested: () => save || updated, local: () => !arb.options.global, write: () => !arb.options.dryRun,
  })) {
    return false
  }
  process.emit('time', 'start', rules.timer)
  if (save) {
    for (const tree of changes(arb, options)) {
      await write(tree)
    }
  }
  if (arb.options.usePackageLock) {
    let format = arb.idealTree.package[indent]
    if (format === undefined) {
      format = rules.indent
    }
    const custom = choose(rules.formatting, { enabled: () => arb.options.formatPackageLock, indent: () => format })
    await arb.idealTree.meta.save({ format: custom ? format : arb.options.formatPackageLock })
  }
  process.emit('time', 'end', rules.timer)
  return true
}
