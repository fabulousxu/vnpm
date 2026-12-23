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
const retire = Symbol.for('retireShallowNodes')
const clean = Symbol.for('removeTrash')
const trash = Symbol.for('trashList')
const mark = Symbol.for('addNodeToTrashList')

const trial = mask => async (Api, effects) => {
  const root = write(resolve('project-' + mask), { keep: { other: 'target' } })
  const dir = resolve(root, mask & 1 ? 'packages/work/node_modules' : 'node_modules')
  const path = resolve(dir, mask & 2 ? '@s/foo' : 'foo')
  const bin = resolve(dir, '.bin/tool')
  const data = { name: 'foo', path, binPaths: mask & 4 ? [bin] : [] }
  write(dir, { bar: { content: 'keep' }, '.bin': { tool: 'old', other: 'keep' } })
  if (!(mask & 8)) {
    if (mask & 16) {
      fs.mkdirSync(resolve(path, '..'), { recursive: true })
      fs.symlinkSync(resolve(root, 'keep'), path)
    } else {
      write(path, { 'package.json': '{}', dir: { file: 'data' }, target: [resolve(root, 'keep')] })
    }
  }
  effects.push(snapshot(root))
  const arb = new Api({ path: root, offline: true })
  const timer = (...event) => effects.push(['timer', ...event])
  process.on('time', timer)
  try {
    if (mask & 32) {
      arb.diff = { children: [{ action: 'CHANGE', actual: data }] }
      await arb[retire]()
      write(path, { 'package.json': '{"name":"replacement"}' })
      if (mask & 4) {
        fs.writeFileSync(bin, 'new')
      }
    } else {
      arb[mark](data)
    }
    if (mask & 64) {
      arb[trash].add(resolve(dir, '@missing/pkg'))
      arb[trash].add(resolve(dir, 'absent'))
    }
    effects.push([...arb[trash]], snapshot(root))
    for (let n = 0; n < 2; ++n) {
      const pending = arb[clean]()
      assert(pending instanceof Promise)
      assert.equal(await pending, undefined)
      effects.push([...arb[trash]], snapshot(root))
      for (const file of arb[trash]) {
        assert.equal(fs.lstatSync(file, { throwIfNoEntry: false }), undefined)
      }
      assert.equal(fs.existsSync(path), !!(mask & 32))
      assert.equal(fs.readFileSync(resolve(root, 'keep/other'), 'utf8'), 'target')
      if (!(mask & 4) || (mask & 32)) {
        assert.equal(fs.readFileSync(bin, 'utf8'), mask & 4 ? 'new' : 'old')
      }
    }
  } finally {
    process.off('time', timer)
    if (Api === original) {
      fs.renameSync(root, root + '-original')
    }
  }
}

const obstacle = (index, prefix, name, link) => async (Api, effects) => {
  const path = write(resolve('obstacle-' + index), { hold: { marker: 'untouched' } })
  const dir = resolve(path, prefix, 'node_modules')
  write(dir, { [name]: link ? [resolve(path, 'hold')] : 'old' })
  const arb = new Api({ path, offline: true })
  const target = resolve(dir, name, 'pkg')
  const ideal = { path: target, top: { path: resolve(path, prefix) } }
  arb.diff = { leaves: [{ action: 'ADD', ideal }] }
  try {
    effects.push(snapshot(path))
    await arb[Symbol.for('createSparseTree')]()
    assert.equal(arb[trash].size, 1)
    effects.push(snapshot(path), [...arb[trash]])
    await arb[clean]()
    effects.push(snapshot(path))
    assert.deepEqual(fs.readdirSync(dir), [name])
    assert(fs.statSync(target).isDirectory())
    assert.equal(fs.readFileSync(resolve(path, 'hold/marker'), 'utf8'), 'untouched')
  } finally {
    if (Api === original) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async (compare, protect) => {
  let ix = 0
  for (const prefix of ['', 'ws']) {
    for (const name of ['@scope', '.store']) {
      for (const link of [false, true]) {
        const { state, logs } = await compare(obstacle(ix++, prefix, name, link))
        assert(!state.error)
        assert(!logs.some(([level]) => level === 'warn'))
      }
    }
  }
  for (let i = 0; i < 128; ++i) {
    const { state, logs } = await compare(trial(i))
    assert(!state.error)
    assert(!logs.some(([level]) => level === 'warn'))
  }
  const path = write(resolve('guarded'), {
    node_modules: {
      '.bin': { directory: { keep: 'bin' } }, '@scope': ['../hold'],
      'some-pkg': { file: 'content' }, '.store': { sample: 'kept' },
    },
    hold: { dep: { value: 'keep' } },
    keep: { other: 'untouched' },
  })
  const before = snapshot(path)
  for (const name of ['', 'keep', 'node_modules', 'node_modules/.bin', 'node_modules/@scope/dep',
    'node_modules/.bin/directory', 'node_modules/some-pkg/file', 'node_modules/.store',
    'node_modules/.store/sample', 'node_modules/@scope']) {
    const file = resolve(path, name)
    const exercise = async arb => {
      arb[trash].add(file)
      await arb[clean]()
      assert.deepEqual(snapshot(path), before)
    }
    const arb = new current({ path, offline: true })
    const { state, logs } = await protect(() => exercise(arb))
    const complete = await protect(Api => exercise(new Api({ path, offline: true })))
    assert.deepEqual(complete.state, state)
    assert.equal(complete.logs.length, 2)
    assert.deepEqual(complete.logs[0].slice(0, 2), ['silly', 'packumentCache'])
    assert.match(complete.logs[0][2], /^heap:\d+ maxSize:\d+ maxEntrySize:\d+$/)
    assert.deepEqual(complete.logs[1], logs[0])
    assert(!state.error)
    assert.equal(logs.length, 1)
    const [level, title, message, failures] = logs[0]
    assert.deepEqual([level, title, message], ['warn', 'cleanup', 'Failed to remove some directories'])
    assert.equal(failures.length, 1)
    assert.equal(failures[0][0], file)
    assert.equal(failures[0][1].code, name.endsWith('directory') ? 'ERR_FS_EISDIR' : 'EUNSAFEPATH')
  }
  for (const bad of [true, false, 0, [], ['node_modules/a'], {}]) {
    const { state } = await protect(() => call('arb.reifyTrash', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-trash', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
