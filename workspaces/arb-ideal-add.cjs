'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { parse } = require('./arb-spec.cjs')
const { isReleaseAgeExcluded, trustedSpecName } = require('./arborist/lib/release-age-exclude.js')
const dependencies = require('./arborist/lib/add-rm-pkg-deps.js')
const realpath = require('./arborist/lib/realpath.js')
const relpath = require('./arborist/lib/relpath.js')
const step = args => call('arb.idealAdd', args)
const rules = step(null)
const resolved = Symbol.for('resolvedAdd')

const releaseAge = (arb, spec) => {
  const { before, minReleaseAgeExclude } = arb.options
  const skip = choose(rules.bypassAge, {
    before: () => before, excluded: () => isReleaseAgeExcluded(trustedSpecName(spec), minReleaseAgeExclude),
  })
  return skip ? null : before
}

const relative = (path, target, name) => {
  const spec = parse(step(['local', relpath(path, target)]), path)
  spec.name = name
  return spec
}

// Named constraints are published immediately. A name or tag resolved
// asynchronously is appended when its own operation finishes.
const add = async (arb, state, tree, { add, saveType = null, saveBundle = false }) => {
  const path = tree.target.path
  await Promise.all(add.map(async raw => {
    let spec = parse(raw)
    const tag = choose(rules.tag, { raw: () => spec.rawSpec, tag: () => spec.type === 'tag' })
    if (choose(rules.lookup, { unnamed: () => !spec.name, tag: () => tag })) {
      const root = choose(rules.root, {
        project: () => tree.isProjectRoot, workspace: () => tree.isWorkspace,
      })
      const pkg = await state.manifest(spec, { ...arb.options, _isRoot: root, before: releaseAge(arb, spec) })
      if (tag) {
        spec = parse(step(['pin', `${pkg.name}`, `${pkg.version}`]))
      }
      spec.name = pkg.name
    }
    const name = spec.name
    const action = choose(rules.rewrite, {
      file: () => spec.type === 'file', directory: () => spec.type === 'directory',
    })
    if (action === 'relative') {
      spec = relative(path, spec.fetchSpec, name)
    } else if (action === 'realpath') {
      try {
        const target = await realpath(spec.fetchSpec, arb[Symbol.for('realpathCache')], arb[Symbol.for('statCache')])
        spec = relative(path, target, name)
      } catch (error) {
        // Keep the original directory spec after a filesystem failure.
        if (String(error?.code).startsWith('EAPI')) {
          throw error
        }
      }
    }
    spec.tree = tree
    arb[resolved].push(spec)
  }))
  dependencies.add({ pkg: tree.package, add: arb[resolved], saveBundle, saveType })
}

module.exports = { add, releaseAge }
