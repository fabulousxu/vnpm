'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { write } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist')
const original = old('@npmcli/arborist')
const build = Symbol.for('build')

const trial = (action, mask, fail) => async (Api, effects) => {
  const arb = new Api({ path: resolve('project'), offline: true })
  const entry = (id, kind, project = false) => {
    const node = { id, get isProjectRoot () { effects.push(['project', id]); return project } }
    return {
      get ideal () { effects.push(['ideal', id]); return node },
      get action () { effects.push(['action', id]); return kind },
      children: [],
    }
  }
  const root = entry('root', 'CHANGE', !!(mask & 16))
  const a = entry('a', action)
  const b = entry('b', 'CHANGE', !!(mask & 32))
  const c = entry('c', 'ADD')
  const d = entry('d', 'CHANGE')
  root.children = [a, , b, c]
  a.children.push(d, c)
  b.children.push(c, root, b)
  c.children = undefined
  const tree = {}
  const link = {
    id: 'link',
    get root () { effects.push('root'); return { target: tree } },
    get parent () { effects.push('parent'); return mask & 1 ? tree : null },
    get inert () { effects.push('inert'); return !!(mask & 2) },
    get target () { effects.push('target'); return { fsTop: mask & 4 ? tree : {} } },
    get isLink () { effects.push('link'); return !!(mask & 8) },
  }
  root.unchanged = [link, link]
  arb.diff = root
  arb.rebuild = async options => {
    assert.deepEqual(Object.keys(options), ['nodes', 'handleOptionalFailure'])
    assert.equal(options.handleOptionalFailure, true)
    const ids = options.nodes.map(n => n.id)
    const include = action === 'ADD' || action === 'CHANGE'
    const expected = [
      ...(include ? ['d', 'c', 'a'] : ['c']), ...((mask & 32) ? [] : ['b']),
      ...((mask & 16) ? [] : ['root']),
      ...((mask & 8) && ((mask & 3) === 1 || (mask & 4)) ? ['link', 'link'] : []),
    ]
    assert.deepEqual(ids, expected)
    for (const item of options.nodes.filter(n => n.id === 'link')) {
      assert.equal(item, link)
    }
    effects.push(['rebuild', ids])
    await Promise.resolve()
    if (fail) {
      throw Object.assign(new Error('controlled'), { code: 'EBUILD' })
    }
  }
  const timer = (...event) => effects.push(['time', ...event])
  process.on('time', timer)
  try {
    const pending = arb[build]()
    assert(pending instanceof Promise)
    effects.push('pending')
    return await pending
  } finally {
    process.off('time', timer)
  }
}

// Public rebuild receives real nodes. Only local bin files are linked.
const disk = (mask, path) => async (Api, effects) => {
  const linked = !!(mask & 1)
  const sample = {
    'package.json': JSON.stringify({ name: 'sample', version: '1.0.0', bin: { sample: 'cli' } }),
    cli: '#!/bin/sh\nexit 0\n',
  }
  write(path, {
    'package.json': JSON.stringify({ name: 'root', version: '1.0.0',
      workspaces: linked ? ['packages/sample'] : [], dependencies: { sample: '1' } }),
    node_modules: { sample: linked ? ['../packages/sample'] : sample },
    ...(linked ? { packages: { sample } } : {}),
  })
  const arb = new Api({ path, offline: true, ignoreScripts: true, binLinks: !(mask & 2) })
  try {
    const root = await arb.loadActual()
    const node = root.children.get('sample')
    assert(node)
    const child = { action: mask & 4 ? 'REMOVE' : 'CHANGE', ideal: node }
    arb.diff = { ideal: root, children: [child], unchanged: mask & 8 ? [node] : [] }
    effects.push(snapshot(path))
    const result = await arb[build]()
    effects.push(snapshot(path), arb.scriptsRun.size)
    assert.equal(arb.scriptsRun.size, 0)
    assert.equal(fs.existsSync(resolve(path, 'node_modules/.bin/sample')),
      !(mask & 2) && (!(mask & 4) || !!(linked && (mask & 8))))
    return result
  } finally {
    if (Api === original) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async (compare, protect) => {
  for (const action of ['ADD', 'CHANGE', 'REMOVE', null]) {
    for (let mask = 0; mask < 64; ++mask) {
      for (const fail of [false, true]) {
        const { state } = await compare(trial(action, mask, fail))
        assert.equal(!!state.error, fail)
        if (fail) {
          assert.equal(state.error.message, 'controlled')
        }
      }
    }
  }
  for (let mask = 0; mask < 16; ++mask) {
    const { state } = await compare(disk(mask, resolve('project-' + mask)))
    assert(!state.error)
  }
  for (const bad of [true, false, [], ['ADD'], 1, {}]) {
    const { state } = await protect(() => call('arb.reifyBuild', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-build', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
