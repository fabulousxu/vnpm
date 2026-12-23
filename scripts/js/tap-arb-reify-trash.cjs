'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const trash = Symbol.for('trashList')
const clean = Symbol.for('removeTrash')
const retire = Symbol.for('retireShallowNodes')

t.test('retirement table, scoped package and bin, repeat cleanup', async t => {
  const path = t.testdir({ node_modules: {
    '@s': { foo: { old: 'payload' } }, '.bin': { cmd: 'shim' }, keep: { data: 'unchanged' },
  } })
  const arb = new Arborist({ path, offline: true })
  const file = resolve(path, 'node_modules/@s/foo')
  const bin = resolve(path, 'node_modules/.bin/cmd')
  arb.diff = { children: [{ action: 'CHANGE', actual: { path: file, binPaths: [bin] } }] }
  await arb[retire]()
  fs.mkdirSync(file)
  fs.writeFileSync(bin, 'replacement')
  t.equal(arb[trash].size, 2)
  for (const item of arb[trash]) {
    t.ok(fs.existsSync(item))
  }
  arb[trash].add(resolve(path, 'missing/node_modules/name'))
  for (let n = 0; n < 2; ++n) {
    t.equal(await arb[clean](), undefined)
    for (const item of arb[trash]) {
      t.notOk(fs.existsSync(item))
    }
    t.equal(fs.readFileSync(bin, 'utf8'), 'replacement')
    t.ok(fs.statSync(file).isDirectory())
    t.equal(fs.readFileSync(resolve(path, 'node_modules/keep/data'), 'utf8'), 'unchanged')
  }
})

t.test('wait for cleanup and report failures once in completion order', async t => {
  const path = t.testdir({ node_modules: {} })
  const arb = new Arborist({ path, offline: true })
  const files = ['x', 'y'].map(name => resolve(path, 'node_modules', name))
  const first = new Error('failure')
  let late
  const test = inject('arb-reify-trash.cjs', {
    'node:fs/promises': { rm: async file => {
      if (file.endsWith('/x')) {
        await new Promise(resolve => { late = resolve })
        throw first
      }
      throw Object.assign(new Error('busy ' + file), { path: file, code: 'EBUSY' })
    } },
  })
  const events = []
  const listener = (...args) => events.push(args)
  process.on('log', listener)
  try {
    files.forEach(name => arb[trash].add(name))
    const pending = test.empty(arb, { retiredPaths: {} })
    await new Promise(resolve => setImmediate(resolve))
    t.same(events, [])
    late()
    await pending
    t.equal(events.length, 1)
    t.same(events[0].slice(0, 3), ['warn', 'cleanup', 'Failed to remove some directories'])
    const [early, last] = events[0][3]
    t.equal(early[0], files[1])
    t.equal(early[1].path, files[1])
    t.equal(early[1].message, 'busy ' + files[1])
    t.equal(last[0], files[0])
    t.equal(last[1], first)
  } finally {
    process.off('log', listener)
  }
})

t.test('sparse preparation may move a non-directory at the scope path', async t => {
  const path = t.testdir({ node_modules: { '@group': 'file' } })
  const arb = new Arborist({ path, offline: true })
  const pkg = resolve(path, 'node_modules/@group/pkg')
  const ideal = { path: pkg, top: { path } }
  arb.diff = { leaves: [{ action: 'ADD', ideal }] }
  await arb[Symbol.for('createSparseTree')]()
  const [old] = arb[trash]
  t.equal(fs.readFileSync(old, 'utf8'), 'file')
  fs.unlinkSync(old)
  fs.mkdirSync(old)
  fs.writeFileSync(resolve(old, 'keep'), 'data')
  await arb[clean]()
  t.equal(fs.readFileSync(resolve(old, 'keep'), 'utf8'), 'data')
  fs.unlinkSync(resolve(old, 'keep'))
  fs.rmdirSync(old)
  fs.writeFileSync(old, 'file')
  await arb[clean]()
  t.notOk(fs.existsSync(old))
  t.ok(fs.statSync(pkg).isDirectory())
})
