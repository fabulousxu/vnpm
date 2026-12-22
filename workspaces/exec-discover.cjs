'use strict'

const { homedir } = require('node:os')
const { dirname, resolve } = require('node:path')
const { callSync } = require('./exec-pure.cjs')
const { request, missing } = require('./exec-match.cjs')
const { localFileExists, fileExists } = require('./libnpmexec/lib/file-exists.js')
const getBin = require('./libnpmexec/lib/get-bin-from-manifest.js')
const isWindows = require('./libnpmexec/lib/is-windows.js')
const { log } = require('./log.cjs')

const introspect = async (paths, cmd, manifest, options) => {
  for (const path of paths) {
    try {
      const pkg = await manifest(path, { ...options, allowDirectory: 'all' })
      if (pkg?.bin && Object.hasOwn(pkg.bin, cmd) && pkg.bin[cmd]) {
        return path
      }
    } catch (err) {
      // Missing or malformed projects are allowed here. Transport and
      // protocol failures must reach the caller.
      if (!['ENOENT', 'ENOTDIR', 'EJSONPARSE', 'EACCES', 'EISDIR'].includes(err.code)) {
        throw err
      }
    }
  }
  return null
}

const direct = async (cmd, localBin, globalPath, globalBin) => {
  const local = await localFileExists(dirname(dirname(localBin)), cmd, '/')
  if (local) {
    return local
  }
  return globalPath && await fileExists(globalBin + '/' + cmd) ? globalBin : null
}

const translated = async (Arborist, options, globalPath, globalBin, spec, name, read) => {
  const arb = new Arborist({ ...options, path: globalPath, global: true })
  let tree
  try {
    tree = await arb.loadActual()
  } catch (err) {
    if (['EAPIPROCESS', 'EAPIPROTOCOL', 'EAPISIZE'].includes(err.code)) {
      throw err
    }
    log.verbose('Could not read global path ' + globalPath + ', ignoring')
    return false
  }
  const match = await missing(tree, spec, read, false, true)
  return !!match.node && fileExists(globalBin + '/' + name)
}

const create = ({ Arborist, manifest, runScript, install }) => async function exec (opts) {
  const {
    args = [], call = '', localBin = resolve('node_modules/.bin'), locationMsg,
    globalBin = '', globalPath, packages: list = [], path = '.', runPath = '.',
    scriptShell = isWindows ? process.env.ComSpec || 'cmd' : 'sh', ...flatOptions
  } = opts
  const inputs = [...list]
  const binPaths = []
  const run = () => runScript({ args, call, flatOptions, locationMsg, path, binPaths, runPath, scriptShell })
  const [immediate, probe] = callSync('exec.initial', [call, args, inputs])
  if (immediate) {
    return run()
  }
  const paths = typeof opts.pkgPath === 'string' ? [opts.pkgPath] : opts.pkgPath || ['.']
  paths.push(path)
  const project = probe ? await introspect(paths, args[0], manifest, flatOptions) : null
  const binary = probe && project === null ? await direct(args[0], localBin, globalPath, globalBin) : null
  const [dir, packages, swap, self] = callSync('exec.lookup',
    [process.cwd(), homedir(), args, inputs, project, binary])
  if (dir !== null) {
    binPaths.push(dir)
    return run()
  }
  let yes = opts.yes
  if (self) {
    flatOptions.installLinks = false
    flatOptions.allowDirectory = 'all'
    yes = true
  }

  // Only share manifests across lookups belonging to one invocation.
  // Adjacent calls can point at different registries and projects.
  const seen = new Map()
  const read = async spec => {
    if (!seen.has(spec.raw)) {
      const options = { ...flatOptions, preferOnline: true, Arborist, _isRoot: true }
      seen.set(spec.raw, await manifest(spec, options))
    }
    return seen.get(spec.raw)
  }
  const tree = await new Arborist({ ...flatOptions, path }).loadActual()
  const needed = []
  let first
  await Promise.all(packages.map(async (raw, index) => {
    const spec = request(raw, path)
    const result = await missing(tree, spec, read)
    if (result.manifest) {
      needed.push({ spec, manifest: result.manifest })
    }
    if (!index) {
      first = result.manifest || result.node.package
    }
  }))

  if (swap) {
    const spec = request(args[0])
    if (spec.type === 'directory') {
      yes = true
    }
    args[0] = getBin(first)
    if (needed.length && globalPath &&
        await translated(Arborist, flatOptions, globalPath, globalBin, spec, args[0], read)) {
      binPaths.push(globalBin)
      return run()
    }
  }
  if (needed.length) {
    if (!flatOptions.npxCache) {
      throw new Error('Must provide a valid npxCache path')
    }
    binPaths.push(await install({ args, packages, needed, first, swap, self, yes, flatOptions, read }))
  }
  return run()
}

module.exports = create
