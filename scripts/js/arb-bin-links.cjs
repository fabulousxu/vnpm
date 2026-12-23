'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, relative, dirname } = require('node:path')
const { write } = require('./arb-tree.cjs')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const scope = require('../../workspaces/arb-rebuild-scope.cjs')
const ops = { ...require('../../workspaces/arb-rebuild-queue.cjs'), ...require('../../workspaces/arb-bin-links.cjs') }
const { check } = require('../../workspaces/arb-bin-check.cjs')
const original = old('@npmcli/arborist/lib/arborist/rebuild.js')(class {})
const oldBins = old('bin-links')
const trash = Symbol.for('trashList')
const preflight = Symbol.for('checkBins')
const optional = Symbol.for('handleOptionalFailure')
let seq = 0

const snapshot = root => {
  const files = []
  const walk = path => {
    const info = fs.lstatSync(path)
    files.push([relative(root, path), info.mode, info.nlink,
      info.isFile() ? fs.readFileSync(path).toString('hex') : info.isSymbolicLink() ? fs.readlinkSync(path) : null])
    if (info.isDirectory()) {
      for (const key of fs.readdirSync(path).sort()) {
        walk(resolve(path, key))
      }
    }
  }
  walk(root)
  return files
}

const trial = (mask, folder, kind, bin) => {
  const base = resolve('tree-' + ++seq)
  const path = resolve(base, 'lib/node_modules', folder)
  const link = !!(mask & 8)
  const globalTop = !!(mask & 1)
  const target = resolve(base, globalTop ? 'bin' : 'lib/node_modules/.bin', 'cmd')
  const physical = link ? resolve(base, 'workspace') : path
  const rel = relative(dirname(target), path)
  const initial = {
    none: null, ordinary: 'keep', same: [rel + '/cli'], previous: [rel + '/old'],
    sibling: [rel + '-alias/cli'], another: ['../another/cli'],
  }
  return async (Api, effects) => {
    const pkg = { name: '@scope/cmd', gypfile: false, bin: structuredClone(bin) }
    if (link) {
      fs.mkdirSync(dirname(path), { recursive: true })
      fs.symlinkSync(relative(dirname(path), physical), path)
    }
    if (kind !== 'dangling') {
      write(physical, { cli: 'cli', 'more.js': 'more' })
    }
    if (initial[kind]) {
      write(dirname(target), { cmd: initial[kind] })
    }
    const root = { path: base }
    const node = {
      path, globalTop, root, depth: 1, isTop: !!(mask & 2), location: 'node_modules/' + folder,
      name: folder, isLink: link, package: pkg,
    }
    node.target = link ? { ...node, path: physical, isLink: false } : node
    const arb = Api === original ? new Api() : {}
    arb[trash] = new Set()
    arb[Symbol.for('bundledPayloadPaths')] = new Set()
    arb[optional] = async (item, pending) => {
      assert.equal(item, node)
      effects.push('observe')
      return pending
    }
    if (Api !== original) {
      arb[preflight] = entry => check(arb, entry)
    }
    arb.options = { global: globalTop, binLinks: true, force: !!(mask & 4), ignoreScripts: true }
    const time = (...args) => effects.push(args)
    const args = { nodes: [node], handleOptionalFailure: !!(mask & 2) }
    effects.push(snapshot(base))
    process.on('time', time)
    try {
      return await (Api === original ? arb.rebuild(args) : scope.run(arb, scope.create(), Api, args))
    } finally {
      process.off('time', time)
      effects.push(pkg, snapshot(base))
      if (Api === original) {
        fs.renameSync(base, base + '-original')
      }
    }
  }
}

const race = (missing, deep, first) => {
  const base = resolve('contenders-' + ++seq)
  return async Api => {
    const paths = (deep ? ['@scope/a', 'b'] : ['a', 'b']).map(name => resolve(base, 'node_modules', name))
    const items = paths.map((path, i) => {
      write(path, missing && i === first ? {} : { cli: 'tool-' + i })
      return { path, package: { name: 'tool', bin: 'cli' } }
    })
    const arb = { options: { force: true } }
    const install = item => Api === original
      ? oldBins({ path: item.path, pkg: item.package, top: false, global: false, force: true })
      : Api.links(arb, item)
    const initial = await Promise.all([install(items[first]), install(items[1 - first])])
    const again = await install(items[1 - first])
    const dest = resolve(base, 'node_modules/.bin/tool')
    if (missing) {
      assert.equal(fs.existsSync(dest), false)
    } else {
      assert.equal(fs.readFileSync(dest, 'utf8'), 'tool-' + first)
    }
    const result = [initial, again, snapshot(base)]
    if (Api === original) {
      fs.renameSync(base, base + '-original')
    }
    return result
  }
}

const tests = async (compare, protect) => {
  let conflicts = 0
  for (const folder of ['x', '@scope/alias']) {
    for (const kind of ['none', 'ordinary', 'same', 'previous', 'sibling', 'another']) {
      for (const declaration of ['cli', { cmd: 'missing' }, { cmd: './cli', more: 'more.js' }, {}, ['cli']]) {
        for (let mask = 0; mask < 16; ++mask) {
          const { state } = await compare(trial(mask, folder, kind, declaration))
          if (state.error) {
            conflicts++
            assert.equal(state.error.message, 'EEXIST: file already exists')
            assert((mask & 1) && !(mask & 4))
          }
        }
      }
    }
  }
  assert(conflicts > 0)
  for (const folder of ['x', '@scope/alias']) {
    for (let mask = 8; mask < 16; mask++) {
      const { state } = await compare(trial(mask, folder, 'dangling', 'cli'))
      assert(!state.error)
    }
  }
  for (let mask = 0; mask < 8; ++mask) {
    const { state } = await compare(race(!!(mask & 1), !!(mask & 2), (mask & 4) ? 1 : 0))
    assert(!state.error)
  }
  for (const invalid of [false, {}, ['skip'], '', 0]) {
    const { state } = await protect(() => call('arb.binLinks', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-bin-links', 'arborist/rebuild', ops, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
