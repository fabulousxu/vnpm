'use strict'

const { call, problem } = require('./bridge.cjs')
const source = require('./pack-source.cjs')
const store = require('./pack-store.cjs')
const run = require('./run-script.cjs')

const steps = (entry, cache) => call('pack.phases', [
  entry.type === 'directory', entry.hooks, Boolean(cache), entry.write,
])

const prepare = async (path, pkg, opts, integrity) => {
  if (pkg.scripts?.prepare) {
    const env = { npm_package_resolved: path, npm_package_integrity: integrity }
    const stdio = opts.foregroundScripts ? 'inherit' : 'pipe'
    await run({ scriptShell: opts.scriptShell || undefined, path, pkg, stdio, event: 'prepare', env })
  }
}

// Directories are explicitly selected by the library caller. Never
// schedule these local lifecycle actions for a fetched tarball.
const build = async (entry, opts) => {
  const path = entry.fetch
  const first = await source.manifest(path, true)
  const stdio = opts.foregroundScripts ? 'inherit' : 'pipe'
  const integrity = opts.integrity ? String(opts.integrity) : null
  const transfer = load => source.retry('file:' + path, integrity, load)
  const session = {}
  let before
  let tarball
  const invoke = async event => {
    switch (event) {
      case 'prepack':
        await run({ ...opts, path, pkg: first, stdio, event })
        break
      case 'refresh':
        // Pacote keeps a successful manifest even on a transfer retry.
        before ||= await source.manifest(path, false)
        break
      case 'prepare':
        await prepare(path, before, opts, integrity)
        break
      case 'archive':
        tarball = await source.directory(path, before, { ...opts, integrity }, session)
        break
      case 'cache':
        await store.record(tarball, opts.cache, integrity, opts)
        break
      case 'write':
        await store.write(tarball, first, opts.packDestination, opts.dryRun)
        break
      case 'postpack': {
        const env = { npm_package_from: tarball.from, npm_package_resolved: tarball.resolved,
          npm_package_integrity: tarball.integrity }
        await run({ ...opts, event, pkg: first, path, stdio, env })
        break
      }
      default:
        throw problem('EAPIPROTOCOL', 'Unexpected pack action')
    }
  }
  const [early, repeated, late] = await steps(entry, opts.cache)
  const apply = async phase => {
    for (const event of phase) {
      await invoke(event)
    }
  }
  await apply(early)
  await transfer(() => apply(repeated))
  await apply(late)
  return tarball
}

module.exports = { build, steps, prepare }
