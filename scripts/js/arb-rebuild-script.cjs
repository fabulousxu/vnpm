'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const scope = require('../../workspaces/arb-rebuild-scope.cjs')
const ops = {
  ...require('../../workspaces/arb-rebuild-queue.cjs'),
  ...require('../../workspaces/arb-bin-links.cjs'),
  script: require('../../workspaces/arb-rebuild-script.cjs'),
}
const trash = Symbol.for('trashList')
const record = [
  'npm_lifecycle_event', 'npm_package_name', 'npm_package_version', 'npm_package_json',
  'npm_package_optional', 'npm_package_dev', 'npm_package_peer', 'npm_package_dev_optional',
  'npm_package_resolved', 'npm_package_integrity', 'NODE_PATH',
].map(key => '"$' + key + '"').join(' ')
const marker = 'printf "<%s>" ' + record + ' >> result'
const trial = (number, mask, opts) => async (Api, effects) => {
  const { link, store, scoped, foregroundScripts, scriptShell, fail, discard, handleOptionalFailure } = opts
  const base = resolve('scripts-' + number)
  const arb = new Api({ path: base, binLinks: false, offline: true, foregroundScripts, scriptShell })
  const name = scoped ? '@group/pkg' : 'plain'
  const location = 'node_modules/' + name
  const path = resolve(base, location)
  const install = marker + (foregroundScripts ? '' : ' && printf "out\\n" && printf "err\\n" >&2') +
    (fail ? ' && exit 7' : '')
  const scripts = opts.multiple ? { preinstall: marker, prepare: marker, install, postinstall: marker } : { install }
  const pkg = { name, version: '2.0.0', _id: name + '@2.0.0', scripts }
  fs.mkdirSync(path, { recursive: true })
  fs.writeFileSync(resolve(path, 'package.json'), JSON.stringify(pkg))
  const target = {
    name, root: { path: base }, path, realpath: path, location, isWorkspace: true,
    package: pkg, binPaths: [], edgesIn: new Set(), edgesOut: new Map(), isInStore: store,
    dev: !!(mask & 1), optional: !!(mask & 2), peer: !!(mask & 4), devOptional: !!(mask & 8),
    integrity: opts.absent ? undefined : 'local-check', resolved: opts.absent ? null : 'file:./pkg',
  }
  target.target = target
  const node = link ? {
    ...target, isLink: true, isStoreLink: store, path: resolve(base, 'link'), location: 'link',
  } : target
  if (discard) {
    arb[trash].add(path)
  }
  const time = (...args) => effects.push(['time', ...args])
  const input = (...args) => effects.push(['input', ...args])
  const previous = process.env.NODE_PATH
  if (opts.previous) {
    process.env.NODE_PATH = resolve(base, 'previous')
  } else {
    delete process.env.NODE_PATH
  }
  process.on('time', time)
  process.on('input', input)
  try {
    const options = { nodes: [node], handleOptionalFailure }
    return Api === original ? await arb.rebuild(options) : await scope.run(arb, scope.create(), ops, options)
  } finally {
    process.off('time', time)
    process.off('input', input)
    if (previous === undefined) {
      delete process.env.NODE_PATH
    } else {
      process.env.NODE_PATH = previous
    }
    const entries = [...arb.scriptsRun]
    assert(entries.every(item => item.pkg === pkg && item.path === path))
    effects.push([...arb[trash]], !!node.inert, entries.length, fs.readdirSync(path).sort().map(file =>
      [file, fs.readFileSync(resolve(path, file)).toString('hex')]))
    // Preserve both directory trees while using the identical path for the next run.
    if (Api === original) {
      fs.renameSync(base, base + '-original')
    }
    // Pass all fields through shape(), including Buffer streams and undefined fields.
    effects.push(require('./api-live.cjs').shape(entries))
  }
}

const tests = async (compare, protect) => {
  let i = 0
  for (const mode of [
    {}, { foregroundScripts: true }, { link: true, multiple: true },
    { store: true }, { store: true, scoped: true, previous: true, scriptShell: '/bin/sh' },
    { store: true, link: true }, { discard: true }, { absent: true },
    { fail: true }, { fail: true, multiple: true, handleOptionalFailure: true },
    { fail: true, foregroundScripts: true }, { scriptShell: resolve('no-shell') },
    { scriptShell: false },
  ]) {
    for (let mask = 0; mask < 16; ++mask) {
      const { state, effects } = await compare(trial(i++, mask, mode))
      const failed = mode.fail || Object.hasOwn(mode, 'scriptShell') && mode.scriptShell !== '/bin/sh'
      const optional = mode.handleOptionalFailure && (mask & 2)
      assert.equal(!!state.error, !!failed && !optional)
      assert.equal(effects.at(-4), !!optional)
      const count = mode.discard || mode.store && mode.link ? 0
        : failed ? Number(!!mode.multiple) : mode.multiple ? 4 : 1
      assert.equal(effects.at(-3), count)
    }
  }
  for (const value of [false, 1, {}, [], [false, false, true], [false, 1, true, false]]) {
    const { state } = await protect(() => call('arb.rebuildScript', value))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-rebuild-script', 'arborist/rebuild', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
