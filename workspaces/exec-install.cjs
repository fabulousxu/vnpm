'use strict'

const { callSync } = require('./exec-pure.cjs')
const prepare = require('./exec-cache.cjs')
const confirm = require('./exec-consent.cjs')
const { inspectedGit } = require('./diff-fetch.cjs')
const { missing } = require('./exec-match.cjs')
const withLock = require('./libnpmexec/lib/with-lock.js')
const review = require('./libnpmexec/lib/strict-allow-scripts-preflight.js')
const getBin = require('./libnpmexec/lib/get-bin-from-manifest.js')

const validate = require('./exec-lease.cjs')
const transaction = Symbol('npx transaction')

const install = Arborist => async ({ args, packages, needed, first, swap, yes, flatOptions, read }) => {
  const cache = await prepare(flatOptions.npxCache, packages)
  const tree = new Arborist({ ...flatOptions, dryRun: false, packageLockOnly: false, path: cache.path })
  return withLock(cache.lock, async signal => {
    const owned = async () => {
      await cache.check()
      signal.throwIfAborted()
      validate.get(signal)()
    }
    await owned()
    const actual = await tree.loadActual()
    const add = []
    const git = []
    let selected = first
    await Promise.all(needed.map(async ({ spec, manifest }) => {
      const item = await missing(actual, spec, read, true)
      if (item.manifest) {
        const fields = callSync('exec.add', [spec.context])
        const source = Object.fromEntries(fields.map(key => [key, item.manifest[key]]))
        add.push(callSync('exec.add', [spec.context, source]))
        const inspection = inspectedGit(item.manifest)
        if (inspection) {
          git.push([spec.raw, ...inspection])
        }
      } else if (swap && selected === manifest) {
        selected = item.node.package
        args[0] = getBin(selected)
      }
    }))
    if (add.length) {
      await confirm(add, yes)
      await owned()
      if (tree[transaction]) {
        await tree[transaction](cache, add, owned, git)
      } else {
        // An injected Arborist has separate ideal-tree and reify methods.
        await review(tree, { ...flatOptions, add })
        await owned()
        await tree.reify({ ...flatOptions, save: true, add })
      }
    }
    await owned()
    await cache.save(owned)
    signal.throwIfAborted()
    return cache.bin
  })
}

module.exports = Object.assign(install, { transaction })
