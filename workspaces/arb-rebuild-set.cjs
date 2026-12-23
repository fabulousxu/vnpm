'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { normalize } = require('./arb-manifest.cjs')
const { isNodeGypPackage } = require('./arb-gyp.cjs')
const { order } = require('./arb-ideal-queue.cjs')
const rules = call('arb.rebuildSet', null)
const trash = Symbol.for('trashList')
const checkBins = Symbol.for('checkBins')

// Wait for every started operation, then propagate the first failure
// in input order even if another operation failed sooner.
const settle = (tasks, values = false) => Promise.allSettled(tasks).then(rows => {
  for (const row of rows) {
    if (row.status === 'rejected') {
      throw row.reason
    }
  }
  if (values) {
    return rows.map(row => row.value)
  }
})

const remember = (node, scripts) => {
  node.target.package.scripts = scripts
  node.package.scripts = scripts
}

const add = async (arb, state, selected, node, initial = true) => {
  if (choose(rules.skip, {
    known: () => selected.has(node), discard: () => arb[trash].has(node.path),
    target: () => arb[trash].has(node.target.path),
  })) {
    return
  }

  if (state.oldMeta === null) {
    const { meta } = node.root
    state.oldMeta = meta && meta.loadedFromDisk && !(meta.originalLockfileVersion >= 2)
  }

  const { package: pkg, hasInstallScript } = node.target
  const { gypfile, bin, scripts = {} } = pkg
  const { preinstall, install, postinstall, prepare } = scripts
  const script = preinstall || install || postinstall || prepare
  if (choose(rules.refresh, {
    initial: () => initial, empty: () => !script, marked: () => hasInstallScript, old: () => state.oldMeta,
  })) {
    // Reserve the identity during I/O. The second pass rechecks both
    // removal paths and the current target, but cannot read the file again.
    selected.add(node)
    const { content } = await normalize(node.path).catch(() => ({ content: {} }))
    selected.delete(node)
    const { scripts = {} } = content
    remember(node, scripts)
    return add(arb, state, selected, node, false)
  }
  const native = choose(rules.native, {
    enabled: () => gypfile !== false, noInstall: () => !install, noPre: () => !preinstall,
  }) && await isNodeGypPackage(node.path).catch(() => false)
  if (choose(rules.include, { bin: () => bin, script: () => script, native: () => native })) {
    if (bin) {
      await arb[checkBins](node)
    }
    if (native) {
      scripts.install = rules.build
      remember(node, scripts)
    }
    selected.add(node)
  }
}

// Postorder within one bundle. Take each sibling snapshot before walking
// any child, and use object identity to stop at a previously visited node.
const descend = (root, submit) => {
  const seen = new Set()
  const stack = [[root, false]]
  while (stack.length) {
    const [node, leaving] = stack.pop()
    if (leaving) {
      submit(node)
    } else if (!seen.has(node)) {
      seen.add(node)
      stack.push([node, true])
      const kids = [...node.children.values()].filter(child => child.inBundle)
      for (let i = kids.length - 1; i >= 0; --i) {
        stack.push([kids[i], false])
      }
    }
  }
}

const collect = async (arb, state, nodes) => {
  const selected = new Set()
  const tasks = []
  const submit = node => tasks.push(add(arb, state, selected, node))
  for (const node of nodes) {
    submit(node)
    let bundles
    if (choose(rules.expand, {
      enabled: () => arb.options.rebuildBundle !== false,
      declared: () => (bundles = node.package.bundleDependencies),
      nonempty: () => bundles.length,
    })) {
      descend(node, submit)
    }
  }
  await settle(tasks)
  return [...selected].sort(order)
}

module.exports = { collect, settle }
