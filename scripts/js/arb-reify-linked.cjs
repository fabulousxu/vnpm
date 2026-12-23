'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, relative } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { files, write } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const Diff = old('@npmcli/arborist/lib/diff.js')
const linked = require('../../workspaces/arb-reify-linked.cjs')
const snapshot = path => files(path).map(([file, mode, count, , , body]) => [file, mode, count, body])
const load = Symbol.for('loadTrees')
const save = Symbol.for('saveIdealTree')
let seq = 0

// Capture the actual tree passed to Diff.calculate at the original
// reifier's public boundary. No filesystem writes occur in this dry run.
const flatten = async (Api, tree, actual) => {
  const arb = new Api({ dryRun: true, installStrategy: 'linked', path: tree.path,
    actualTree: actual, idealTree: tree, offline: true, audit: false })
  if (Api === current) {
    return linked.flatten(arb.idealTree, arb.actualTree)
  }
  arb[load] = async () => {}
  arb.createIsolatedTree = async () => tree
  const saved = Diff.calculate
  const stop = new Error('observed diff input')
  let wrapper
  try {
    Diff.calculate = options => {
      wrapper = options.actual
      throw stop
    }
    await arb.reify()
    assert.fail('missing diff')
  } catch (error) {
    if (error !== stop) {
      throw error
    }
    return wrapper
  } finally {
    Diff.calculate = saved
  }
}

const view = (mask, kind) => {
  const path = write(resolve('wrap-' + seq++), { target: {}, wrong: {}, nested: {} })
  const realpath = resolve(path, 'target')
  const missing = resolve(path, 'missing')
  const file = resolve(path, 'entry')
  if (kind !== 'absent') {
    fs.symlinkSync(kind === 'wrong' ? 'wrong' : kind === 'broken' ? 'missing' : 'target', file)
  }
  return async Api => {
    const actual = {
      path, package: {}, isLink: !!(mask & 1), realpath, target: {}, integrity: 'local',
      binPaths: ['sample'], children: new Map([['old', {}]]), edgesOut: new Map(), inventory: new Map(),
    }
    const node = { location: 'target', path: realpath, name: 'item', package: { name: 'item' } }
    const target = mask & 2 ? missing : realpath
    const link = {
      isLink: true, target: node, realpath: target, path: file, name: 'entry', package: node.package,
      resolved: mask & 4 ? 'file:.store/item' : 'file:../other',
    }
    const list = mask & 8 ? [link, node] : [node, link]
    if (mask & 16) {
      list.push({ ...node, name: 'again' }, link)
    }
    const ideal = { path, children: new Map(list.entries()) }
    const before = files(path)
    try {
      const result = await flatten(Api, ideal, actual)
      const entries = result.children
      const rows = [...entries].map(([key, item]) => [
        key, item.name, item.isLink, item.path, item.realpath, item.resolved, item.package === node.package,
        item.target === node, item.target === item, item.target === entries.get(realpath),
      ])
      return [result.constructor.name, result.root === result, result.target === actual.target,
        result.binPaths === actual.binPaths, result.edgesOut === actual.edgesOut, result.fsChildren.size,
        result.integrity, result.inventory === actual.inventory, rows, entries.get('old') === actual.children.get('old'),
        entries.get('none'), Object.keys(result)]
    } finally {
      assert.deepEqual(files(path), before)
    }
  }
}

const hidden = (locations, mask) => {
  const path = resolve('hidden-' + seq++)
  return async (Api, effects) => {
    write(path, { node_modules: mask & 1 ? { '.package-lock.json': 'old' } : {} })
    const tree = { realpath: path, children: new Map(), fsChildren: new Set() }
    const member = {
      location: 'packages/item', name: 'item', path: resolve(path, 'packages/item'),
      package: { name: 'item', version: '1.2.0' }, root: tree, isWorkspace: true,
    }
    member.realpath = member.path
    if (mask & 2) {
      tree.fsChildren.add(member)
    }
    for (const [index, location] of locations.entries()) {
      const at = resolve(path, location)
      assert(!relative(path, at).startsWith('..'))
      const link = !!(mask & 4)
      const node = {
        path: at, location, root: tree, name: 'item', optional: !!(index % 2),
        realpath: link ? member.path : at, isLink: link, package: member.package, target: member,
        isUndeclaredWorkspaceLink: !!(mask & 8) && !index,
      }
      tree.children.set(index, node)
      if (mask & 16) {
        tree.children.set(-1 - index, node)
      }
    }
    const arb = new Api({ offline: true, ignoreScripts: true, audit: false, packageLockOnly: true,
      path, installStrategy: 'linked', idealTree: new Api.Node({ path, pkg: { name: 'app' } }) })
    effects.push(snapshot(path))
    try {
      if (Api === original) {
        arb[load] = async () => {}
        arb[save] = async () => {}
        arb.createIsolatedTree = async () => tree
        await arb.reify()
      } else {
        await linked.save(arb, tree)
      }
    } finally {
      effects.push(snapshot(path))
      if (Api === original) {
        fs.renameSync(path, path + '-original')
      }
    }
  }
}

const tests = async (compare, protect) => {
  for (const kind of ['absent', 'right', 'wrong', 'broken']) {
    for (let i = 0; i < 32; i++) {
      const { state } = await compare(view(i, kind))
      assert.equal(!!state.error, !['absent', 'broken'].includes(kind) && (i & 6) === 2)
    }
  }
  const nm = 'node_modules/'
  const base = nm + '.store/'
  const entries = [
    [], [nm + 'item'], [base + 'item@1-tag/' + nm + 'item', nm + 'item'],
    [base + '@scope/item@1-tag/' + nm + '@scope/item', base + '@scope/item@1-tag/' + nm + 'dep'],
    [base + 'a/' + nm + '.store/incomplete', base + 'b/' + nm + '.store/c/' + nm + 'other'],
    [base + 'a/' + nm + 'b/' + nm + 'item', base + 'empty', base + '/node_modules/item'],
    ['node_modules\\.store\\@s\\x\\node_modules\\item', base + 's\nkey/' + nm + 'item'],
    ['.store/top/' + nm + 'x', base + '.store/' + nm + 'item', base + '/node_modules/item/' + nm + 'leaf'],
  ]
  for (const names of entries) {
    for (let i = 0; i < 32; i++) {
      const { state } = await compare(hidden(names, i))
      assert(!state.error)
    }
  }
  for (const bad of [0, [], {}, true, [null]]) {
    const { state } = await protect(() => call('arb.reifyLinked', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-linked', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
