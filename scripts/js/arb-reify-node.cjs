'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, relative, join } = require('node:path')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const { write, files } = require('./arb-tree.cjs')
const { snapshot, cacheFiles } = require('./arb-package-files.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist')
const controlled = require('../../workspaces/arb-reify-node.cjs')
const original = old('@npmcli/arborist')
const ref = createRequire(old.resolve('@npmcli/arborist/lib/arborist/reify.js'))
const { patchIntegrity } = ref('../patch.js')
const { createTwoFilesPatch } = ref('diff')
const pacote = ref('pacote')
const reify = Symbol.for('reifyNode')
const trash = Symbol.for('trashList')
const check = Symbol.for('checkBins')
const optional = Symbol.for('handleOptionalFailure')
const registry = 'https://registry.test/'
const source = resolve('source')
const cache = resolve('cache')
const file = resolve(source, 'pkg.tgz')
const patch = createTwoFilesPatch('a/x', 'b/x', 'old\n', 'new\n')
write(join(source, 'package'), {
  'package.json': JSON.stringify({ name: 'demo', version: '1.0.0', scripts: {
    install: 'do-not-run', postinstall: false,
  } }),
  x: 'old\n', nested: { payload: 'archive' },
})
old('tar').c({ file, cwd: source, gzip: true, portable: true, sync: true }, ['package'])

const trial = (index, mode, mask) => async (Api, trace) => {
  const base = write(resolve('case-' + index), { 'one.patch': patch, actual: { x: 'real' } })
  const name = mask & 1 ? '@scope/demo' : 'demo'
  const isInStore = !!(mask & 2)
  const parent = { path: isInStore ? resolve(base, 'node_modules/.store/box') : base }
  const path = resolve(parent.path, 'node_modules', name)
  const binPaths = [resolve(parent.path, 'node_modules/.bin/tool')]
  const location = relative(base, path)
  const pkg = { name: mode.nameless ? '' : 'demo', version: '1.0.0', _id: name + '@1.0.0',
    scripts: { preinstall: 'prior' }, deprecated: mask & 4 ? 'old version' : undefined }
  const node = {
    name, package: pkg, path, location, parent, fsParent: parent, binPaths,
    version: mode.unversioned ? '' : pkg.version, edgesIn: new Set(), edgesOut: new Map(),
    resolved: mode.real ? 'file:' + file : mode.resolved, integrity: null, isInStore,
    isRootDependency: !!(mask & 8), optional: !!(mask & 16),
    isLink: mode.link, realpath: resolve(base, 'actual'), isUndeclaredWorkspaceLink: mode.undeclared,
  }
  if (mode.patch) {
    node.patched = { path: 'one.patch', integrity: patchIntegrity(mode.badPatch ? 'changed' : patch) }
  }
  if (mode.owner) {
    const from = { isProjectRoot: mode.owner === 'root', isWorkspace: mode.owner === 'member' }
    node.edgesIn.add({ name, spec: '*', rawSpec: '*', from, valid: !mode.invalid, optional: true, to: node })
  }
  write(cache, {})
  assert.deepEqual(fs.readdirSync(cache), [])
  const arb = new Api({
    path: base, cache, registry, preferOnline: true, offline: true, ignoreScripts: true,
    replaceRegistryHost: 'npmjs', allowRemote: 'none', allowFile: mode.deny ? 'none' : mode.restrict ? 'root' : 'all',
  })
  if (mode.unset) {
    arb.options.replaceRegistryHost = undefined
  }
  arb.addTracker('reify')
  const initial = files(source)
  const timers = (...args) => trace.push(['timer', ...args])
  const progress = (...args) => trace.push(['progress', ...args])
  const oldCheck = arb[check]
  const oldHandle = arb[optional]
  arb[check] = async item => {
    trace.push(['check', item === node])
    if (mode.check) {
      throw Object.assign(new Error('controlled bin refusal'), { code: 'EEXIST' })
    }
    return oldCheck.call(arb, item)
  }
  arb[optional] = (item, task) => {
    trace.push(['optional', item === node, task instanceof Promise])
    return oldHandle.call(arb, item, task)
  }
  const fake = async (spec, dir, opts) => {
    trace.push(['deliver', spec, dir, opts._isRoot, opts.resolved, opts.integrity, opts.allowRemote,
      opts.replaceRegistryHost, opts.path, opts.offline, opts.cache, opts.ignoreScripts,
      opts.packumentCache === arb.options.packumentCache, opts.Arborist === Api])
    if (mode.fail) {
      throw Object.assign(new Error('controlled extraction'), { code: 'EOTHER' })
    }
    write(dir, {
      x: 'old\n', 'package.json': JSON.stringify({ name, scripts: { install: 'found', bad: false } }),
    })
  }
  const oldExtract = pacote.extract
  const start = Date.now()
  try {
    process.on('time', timers)
    process.on('progress', progress)
    if (!mode.real && Api === original) {
      pacote.extract = fake
    }
    const pending = mode.real || Api === original ? arb[reify](node)
      : controlled(arb, { validated: new Set(), retiredPaths: {}, createdLinks: new Set() },
        node, (owner, ...args) => { assert.equal(owner, arb); return fake(...args) })
    trace.push(['returned', pending instanceof Promise, node.inert])
    const result = await pending
    assert.equal(result, node)
    if (mode.patch && !mode.badPatch) {
      assert.equal(fs.readFileSync(join(path, 'x'), 'utf8'), 'new\n')
    }
    return result === node
  } finally {
    process.off('time', timers)
    process.off('progress', progress)
    pacote.extract = oldExtract
    trace.push([node.parent === parent, node.fsParent === parent, node.inert, node.package,
      node.patched, [...arb[trash]], snapshot(base)])
    trace.push(cacheFiles(cache, Api === original, index, start))
    fs.rmSync(cache, { recursive: true })
    assert.deepEqual(files(source), initial)
    fs.rmSync(base, { recursive: true })
  }
}

const tests = async (compare, protect) => {
  let index = 0
  for (const mode of [
    {}, { nameless: true }, { unversioned: true }, { resolved: 'file:demo.tgz' },
    { resolved: 'https://registry.npmjs.org/demo/-/demo-1.tgz', owner: 'root' },
    { resolved: registry + 'demo/-/demo.tgz', owner: 'member' },
    { resolved: registry + 'demo/-/demo.tgz', owner: 'dep' },
    { resolved: registry + 'demo/-/demo.tgz', owner: 'root', invalid: true },
    { resolved: 'https://other.test/ordinary.tgz', owner: 'member' },
    { resolved: 'http://[' }, { link: true }, { link: true, undeclared: true },
    { patch: true }, { patch: true, badPatch: true }, { check: true }, { fail: true },
    { unset: true }, { unset: true, resolved: registry + 'demo/-/demo.tgz', owner: 'member' },
    { unset: true, resolved: registry + 'demo/-/demo.tgz', owner: 'root', invalid: true },
    { real: true }, { real: true, patch: true }, { real: true, deny: true },
    { real: true, restrict: true, owner: 'dep' }, { real: true, restrict: true, owner: 'member' },
  ]) {
    for (let mask = 0; mask < 32; ++mask) {
      const { state } = await compare(trial(index++, mode, mask))
      const denied = mode.deny || (mode.restrict && mode.owner === 'dep' && !(mask & 8))
      assert.equal(!!state.error, !!(mode.badPatch || ((mode.check || mode.fail || denied) && !(mask & 16))))
    }
  }
  for (const bad of [0, [], false, {}, ['timer'], ['spec', 'a', null], ['deprecated', 2, 'message']]) {
    const { state } = await protect(() => call('arb.reifyNode', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-node', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
