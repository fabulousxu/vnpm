'use strict'

const { dirname, join, relative, resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const debug = require('./arborist/lib/debug.js')
const { directoryAt } = require('./arb-reify-path.cjs')
const list = require('./arb-reify-contents.cjs')
const { settle } = require('./arb-rebuild-set.cjs')
const { selected, strict, failure, aggregate } = require('./arb-reify-retire.cjs')
const rules = call('arb.reifyRestore', null)
const move = Symbol.for('moveContents')
const rename = Symbol.for('renamePath')
const reify = Symbol.for('reifyNode')
const undo = Symbol.for('rollbackCreateSparseTree')

const child = (arb, base, retired, path) => {
  const target = call('arb.reifyRestore', ['child', relative(arb.path, base),
    relative(arb.path, retired), relative(base, path)])
  return resolve(arb.path, target)
}

// The supplied manifest belongs to the node, even when the just-created
// sparse directory has no package.json. A scoped bin moves two levels up.
const contents = async (arb, node, source) => {
  const rel = key => relative(arb.path, key)
  call('arb.reifyPath', ['pair', rel(source), rel(node.path)])
  const files = await list(source, node.package)
  const targets = files.map(file => resolve(node.path, relative(source, file)))
  call('arb.reifyExtract', ['clean', rel(source), files.map(rel)])
  call('arb.reifyExtract', ['clean', rel(node.path), targets.map(rel)])
  return settle(files.map((file, i) => arb[rename](file, targets[i])), true)
}

const create = path => directoryAt(path, true, () => {})

const start = (arb, state) => {
  process.emit('time', 'start', rules.timer)
  const moves = state.retiredPaths
  const history = state.retiredUnchanged = {}
  const groups = arb.diff.children.map(diff => {
    if (!selected(diff)) {
      return
    }
    const realFolder = diff.actual.path
    const retireFolder = moves[realFolder]
    debug(() => {
      if (!retireFolder) {
        throw Object.assign(new Error(rules.missing), {
          realFolder, retireFolder, actual: diff.actual, ideal: diff.ideal, action: diff.action,
        })
      }
    })
    history[retireFolder] = []
    return settle(diff.unchanged.map(node => {
      const mode = choose(rules.mode, {
        link: () => node.isLink, bundled: () => node.inDepBundle,
        present: () => !state.bundleMissing.has(node),
      })
      if (mode === 'link') {
        call('arb.reifyLink', ['slot', relative(arb.path, node.path)])
        return create(dirname(node.path)).then(() => arb[reify](node))
      }
      if (mode === 'skip') {
        return
      }
      const source = child(arb, realFolder, retireFolder, node.path)
      history[retireFolder].push(node)
      const names = node.package.bundleDependencies
      const nested = choose(rules.nested, { declared: () => names, nonempty: () => names.length })
      const dir = nested ? join(node.path, rules.modules) : node.path
      return create(dir).then(() => arb[move](node, source))
    }))
  })
  return settle(groups).then(() => process.emit('time', 'end', rules.timer))
}

const rollback = (arb, state, error) => {
  const real = new Map(Object.entries(state.retiredPaths).map(([path, retired]) => [retired, path]))
  const report = strict(error)
  const failures = []
  const groups = Object.entries(state.retiredUnchanged).map(([retired, nodes]) =>
    settle(nodes.map(node => {
      const path = child(arb, real.get(retired), retired, node.path)
      const restoring = arb[move]({ ...node, path }, node.path)
      if (!report) {
        return restoring
      }
      return restoring.catch(cause => {
        failures.push(failure('restore', node.path, cause))
      })
    })))
  return settle(groups).then(() => {
    if (failures.length) {
      throw aggregate(failures, error)
    }
    return arb[undo](error)
  })
}

module.exports = { start, contents, rollback }
