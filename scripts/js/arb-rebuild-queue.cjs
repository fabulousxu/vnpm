'use strict'

// Queue membership is observable before any command or link is run.
// On each run/link timer, report the exact path checked by the original
// removal list and classify it as removed for that operation.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const scope = require('../../workspaces/arb-rebuild-scope.cjs')
const queue = require('../../workspaces/arb-rebuild-queue.cjs')
const original = old('@npmcli/arborist/lib/arborist/rebuild.js')(class {})
const trash = Symbol.for('trashList')
const payload = Symbol.for('bundledPayloadPaths')
const check = Symbol.for('checkBins')
const scripts = {
  preinstall: 'printf pre', prepare: 'printf prep', install: 'printf install', postinstall: 'printf post',
}

const observe = (arb, rows, phase, path) => {
  if (rows.length) {
    process.emit('time', 'start', phase)
    for (const row of rows) {
      assert(arb[trash].has(path(row)))
    }
    process.emit('time', 'end', phase)
  }
}

const ops = {
  ...queue,
  async script (arb, state, event) {
    observe(arb, state.queues[event], 'build:run:' + event, n => n.target.path)
  },
  async bins (arb, state) {
    observe(arb, state.queues.bin, 'build:link', n => n.path)
  },
}

const trial = (mask, policy, mode = {}) => async (Api, effects) => {
  const arb = Api === original ? new Api() : {}
  const base = resolve('local')
  const root = { path: base }
  const path = resolve(base, 'node_modules/a')
  const pkg = Object.freeze({
    bin: mask & 1 ? { a: 'cli' } : null,
    scripts: Object.freeze(mode.scripts || scripts), gypfile: false,
  })
  const identity = mode.local === 'installed' ? 'file:' + path : mode.local ? 'file:./node_modules/a' : 'https://registry.test/a/-/a-1.0.0.tgz'
  const target = {
    root, name: mode.name === undefined ? 'a' : mode.name, location: 'node_modules/a', depth: 1,
    path, realpath: path, package: pkg, resolved: identity, inBundle: !!(mask & 8),
    isInStore: !!(mask & 16), isWorkspace: !!(mask & 32), isRegistryDependency: !mode.local,
    ...mode.target,
  }
  target.target = target
  if (mode.self) {
    target.root = target
  }
  const link = {
    path: resolve(base, 'link'), depth: 1, package: pkg, target, isLink: true, root,
    isWorkspace: !!(mask & 64), isStoreLink: !!target.isInStore, ...mode.link,
  }
  const nodes = [mask & 2 ? link : target]
  if (mode.repeat) {
    nodes.push({ ...link, path: resolve(base, 'second') })
  }
  arb.options = {
    ignoreScripts: !!(mask & 128), binLinks: true, strictAllowScripts: !!(mask & 4),
    allowScripts: policy, allowScriptsOwnerPaths: mask & 256 ? [path] : undefined,
    dangerouslyAllowAllScripts: !!(mask & 512), ...mode.options,
  }
  arb[payload] = new Set(mask & 1024 ? [resolve(base, 'node_modules')] : mode.paths || [])
  let active
  const time = (op, key) => {
    effects.push([op, key])
    if (key === 'build:link' || key.startsWith('build:run:')) {
      active = op === 'start' ? key : undefined
    }
  }
  arb[trash] = {
    has (path) {
      if (active) {
        effects.push([active, path])
        return true
      }
      return false
    },
  }
  arb[check] = async node => { effects.push(['bin', node.path]) }
  process.on('time', time)
  try {
    if (Api === original) {
      await arb.rebuild({ nodes })
    } else {
      await scope.run(arb, scope.create(), Api, { nodes })
    }
    return effects.filter(([key]) => key === 'build:link' || key.startsWith('build:run:'))
  } finally {
    process.off('time', time)
  }
}

const tests = async (compare, protect) => {
  let failures = 0
  for (const policy of [null, { a: true }, { 'a@1.0.0': false }]) {
    for (let mask = 0; mask < 2048; ++mask) {
      const { state, effects } = await compare(trial(mask, policy))
      if (state.error) {
        failures++
        assert(mask & 4)
        assert.match(state.error.message, /^--strict-allow-scripts: /)
        assert(!effects.some(([key]) => key.startsWith('build:run:')))
      } else {
        assert.equal(effects.filter(([key]) => key === 'build:link').length, mask & 1 ? 1 : 0)
        if (mask & 128) {
          assert(!effects.some(([key]) => key.startsWith('build:run:')))
        }
      }
    }
  }
  assert(failures > 0)
  for (const mode of [
    { local: true }, { local: true, name: '', repeat: true }, { local: true, repeat: true },
    { local: 'installed', repeat: true }, { local: 'installed', name: '', repeat: true },
    { target: { isProjectRoot: true } }, { target: { isOwnerWorkspace: true } }, { self: true },
    { link: { isProjectRoot: true } }, { scripts: { prepare: 'printf x' } }, { scripts: {} },
    { options: { strictAllowScriptsPolicy: { a: false } } }, { options: { strictAllowScriptsPolicy: {} } },
    { paths: [resolve('local/node_modules/ab')] }, { paths: [resolve('local/node_modules/a')] },
  ]) {
    for (const policy of [undefined, { a: true }, { 'file:./node_modules/a': true }]) {
      for (let mask = 0; mask < 8; ++mask) {
        await compare(trial(mask, policy, mode))
      }
    }
  }
  for (const invalid of [false, 1, 'x', [], ['help', false], ['help', [null]], ['help', [1]], {}]) {
    const { state } = await protect(() => call('arb.rebuildQueue', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-rebuild-queue', 'arborist/rebuild', ops, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
