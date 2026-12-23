'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { files, write, graph } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const finish = require('../../workspaces/arb-reify-finish.cjs')
const trash = Symbol.for('trashList')
const load = Symbol.for('loadTrees')
const diff = Symbol.for('diffTrees')
const save = Symbol.for('saveIdealTree')
const marker = 'printf "%s\\n" "$npm_lifecycle_event" >> events'
const events = ['predependencies', 'dependencies', 'postdependencies']

const pair = (Api, path, mask) => {
  const build = ideal => {
    const version = ideal ? '2.0.0' : '1.0.0'
    const pkg = { name: 'app', version, dependencies: { common: '*', ws: '*', next: '*' } }
    const tree = new Api.Node({ path, pkg })
    const add = name => new Api.Node({ parent: tree, name, pkg: { name, version } })
    const common = add('common')
    const other = add(ideal ? 'next' : 'old')
    const member = new Api.Node({ root: tree, path: resolve(path, ideal && mask & 1 ? 'other' : 'work'),
      pkg: { name: 'ws', version } })
    const link = new Api.Link({ parent: tree, name: 'ws', target: member })
    const orphan = new Api.Node({ root: tree, path: resolve(path, 'orphan'), pkg: { name: 'orphan', version } })
    const meta = new Api.Shrinkwrap({ path })
    meta.reset()
    tree.meta = meta
    return { tree, common, link, member, other, orphan }
  }
  return [build(true), build(false)]
}

const trial = (mask, mode, path) => async (Api, trace) => {
  const dryRun = !mode.write
  const linked = !!mode.linked
  const scripts = Object.fromEntries(events.filter((_, i) => mode.bits & (1 << i)).map(event =>
    [event, mode.fail === event ? marker + ' && exit 6' : marker]))
  const [ideal, actual] = pair(Api, path, mask)
  if (mode.write) {
    write(path, { node_modules: {}, 'package.json': JSON.stringify({ name: 'app', scripts }) })
    ideal.tree.package.scripts = scripts
  }
  const arb = new Api({
    path, offline: true, dryRun, packageLockOnly: !dryRun, audit: false, global: mode.global,
    ignoreScripts: mode.ignore, foregroundScripts: mode.foreground,
    installStrategy: linked ? 'linked' : 'hoisted', idealTree: ideal.tree, actualTree: actual.tree,
  })
  const isolated = { realpath: path, children: new Map(), fsChildren: new Set() }
  const filterSet = new Set()
  if (mask & 2) {
    filterSet.add(ideal.tree)
    filterSet.add(actual.tree)
    if (mask & 4) {
      filterSet.add(ideal.common)
      filterSet.add(actual.other)
    }
    if (mask & 8) {
      filterSet.add(actual.link)
    }
    if (mask & 16) {
      filterSet.add(ideal.other)
    }
  }
  if (mask & 32) {
    ideal.common.inert = true
  }
  if (mask & 64) {
    arb[trash].add(ideal.other.path)
    arb[trash].add(resolve(path, 'node_modules/unlisted'))
  }
  const ready = () => {
    arb.diff = mode.missing ? null : { filterSet, children: mode.unchanged ? [] : [{}] }
    arb.auditReport = { then (done) { trace.push('report'); done('finished') } }
    ideal.tree.meta.save = async () => {
      trace.push(['save', arb.actualTree === ideal.tree, arb.idealTree === null])
      if (mode.fail === 'save') {
        throw new Error('save failed')
      }
      if (mode.change) {
        arb.options.dryRun = true
      }
    }
  }
  const time = (...args) => trace.push(['time', ...args])
  const input = (...args) => trace.push(['input', ...args])
  const progress = (...args) => trace.push(['progress', ...args])
  process.on('time', time)
  process.on('progress', progress)
  process.on('input', input)
  try {
    let output
    if (Api === original) {
      arb[load] = async () => {}
      arb[diff] = () => {}
      arb[save] = ready
      arb.createIsolatedTree = async () => isolated
      output = await arb.reify()
    } else {
      arb.addTracker('reify')
      process.emit('time', 'start', 'reify')
      ready()
      output = await finish(arb, linked, isolated)
    }
    assert.equal(output, ideal.tree)
    assert.equal(arb.actualTree, ideal.tree)
    assert.equal(arb.idealTree, null)
    assert.equal(arb.auditReport, 'finished')
    return graph(output, Api)
  } finally {
    process.off('time', time)
    process.off('input', input)
    process.off('progress', progress)
    const { filename, hiddenLockfile, lockfileVersion } = ideal.tree.meta
    trace.push([filename, hiddenLockfile, lockfileVersion, arb.actualTree === ideal.tree, arb.idealTree === null,
      arb.auditReport === 'finished', arb.scriptsRun.size, [...arb[trash]]])
    trace.push([ideal, actual].map(side => Object.values(side).map(node =>
      [node.root === ideal.tree, node.root === actual.tree, node.parent?.location, node.location,
        node.inert, node.dev, node.peer, node.optional, node.extraneous])))
    if (mode.write) {
      trace.push(files(path).map(([file, permissions, links, , , bytes]) => [file, permissions, links, bytes]))
      if (Api === original) {
        fs.renameSync(path, path + '-original')
      }
    }
  }
}

const tests = async (compare, protect) => {
  let seq = 0
  const next = () => resolve('sample-' + seq++)
  for (const mode of [{}, { linked: true }, { global: true }, { missing: true }]) {
    for (let i = 0; i < 128; ++i) {
      const { state } = await compare(trial(i, mode, next()))
      assert(!state.error)
    }
  }
  for (const mode of [
    {}, { ignore: true }, { unchanged: true }, { missing: true }, { linked: true }, { change: true },
    { foreground: true }, { fail: 'save' }, ...events.map(fail => ({ fail })),
  ]) {
    for (let bits = 0; bits < 8; bits++) {
      const { state } = await compare(trial(0, { ...mode, bits, write: true }, next()))
      assert.equal(!!state.error, mode.fail === 'save' || !!(mode.fail && bits & (1 << events.indexOf(mode.fail))))
    }
  }
  for (const bad of [false, true, 1, 'reify', {}, []]) {
    const { state } = await protect(() => call('arb.reifyFinish', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-finish', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
