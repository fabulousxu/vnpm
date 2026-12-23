'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const sweep = require('../vnpm-adapter/workspaces/arb-reify-sweep.cjs')

const sample = t => {
  const pkg = { 'package.json': '{}' }
  const path = t.testdir({
    node_modules: {
      '.store': { '@scope': { 'x@1': pkg, 'x@2': pkg }, '@old': { 'y@2': pkg }, '@file': 'unused' },
      '.bin': { x: 'ok', 'x.cmd': 'ok', 'x.ps1': 'ok', other: 'unowned' },
      x: pkg, y: pkg, z: pkg, '@pkg': { old: pkg }, '@bad': 'file', test: 'file', ordinary: {},
    },
    work: { node_modules: { z: pkg } }, ignore: { node_modules: { z: pkg } }, hold: { keep: pkg },
  })
  const nm = resolve(path, 'node_modules')
  fs.symlinkSync('../work', resolve(nm, 'link'))
  fs.symlinkSync('../hold', resolve(nm, '@linked'))
  fs.symlinkSync('../hold', resolve(nm, 'implicit'))
  const children = [
    { location: 'node_modules/.store/@scope/x@1/node_modules/@scope/x', isInStore: true },
    { location: 'node_modules/.store/skip/node_modules/x' },
    { location: 'node_modules/x', package: { bin: { x: 'tool' } } },
    { location: 'node_modules/y', isLink: true },
    { location: 'node_modules/implicit', isLink: true, isUndeclaredWorkspaceLink: true },
  ]
  const fsChildren = ['work', 'ignore'].map(name => ({ name, packageName: '@s/' + name, path: resolve(path, name) }))
  return { path, options: { workspaces: [], workspacesEnabled: true }, idealTree: { children, fsChildren } }
}

t.test('filter, keep untouched entries, stale shims and store keys', async t => {
  const arb = sample(t)
  const names = dir => fs.readdirSync(resolve(arb.path, dir)).sort()
  const nm = 'node_modules'
  arb.options.workspaces = ['work']
  await sweep(arb, true)
  t.same(names('work/node_modules'), [])
  t.same(names('ignore/node_modules'), ['z'])
  t.same(names(nm + '/.store'), ['@file', '@scope'])
  t.same(names(nm + '/.store/@scope'), ['x@1'])
  t.ok(names(nm).includes('z'))
  arb.options.includeWorkspaceRoot = true
  await sweep(arb, true)
  t.same(names(nm), ['.bin', '.store', '@bad', '@linked', 'ordinary', 'test', 'x', 'y'])
  t.same(names(nm + '/.bin'), ['x', 'x.cmd', 'x.ps1'])
  t.same(names('hold'), ['keep'])
  arb.options.workspaces = []
  await sweep(arb, true)
  t.same(names('ignore/node_modules'), [])
  arb.options.workspacesEnabled = false
  await sweep(arb, false)
  t.ok(names(nm).includes('.store'))
  arb.options.workspacesEnabled = true
  await sweep(arb, false)
  t.notOk(names(nm).includes('.store'))
  await sweep(arb, false)
  await sweep({ ...arb, path: resolve(arb.path, 'missing') }, false)
})

t.test('no traversal of directory links, preserve original cleanup errors', async t => {
  const arb = sample(t)
  fs.symlinkSync('../hold', resolve(arb.path, 'work/node_modules/.bin'))
  const records = []
  const error = Object.assign(new Error('busy'), { code: 'EBUSY' })
  const listener = (level, category, message, detail) => {
    if (level === 'warn') {
      records.push([category, message, detail])
    }
  }
  process.on('log', listener)
  try {
    const denied = inject('arb-reify-sweep.cjs', {
      'arb-reify-trash.cjs': { remove: async () => { throw error } },
    })
    await denied(arb, true)
    await denied(arb, false)
    t.ok(records.every(([title]) => title === 'cleanup'))
    t.ok(records.some(([, , e]) => e.code === 'EUNSAFEPATH'))
    for (const key of ['orphaned store entry', 'orphaned entry', 'stale bin link', 'stale .store directory']) {
      t.ok(records.some(([, message, e]) => message.includes(key) && e === error))
    }
  } finally {
    process.off('log', listener)
  }
})

t.test('concurrent removal and unexpected I/O errors', async t => {
  const arb = sample(t)
  const gone = Object.assign(new Error('gone'), { code: 'ENOENT' })
  const io = inject('arb-reify-sweep.cjs', {
    'node:fs/promises': { readlink: async () => { throw gone } },
    'node:fs': { existsSync: file => {
      if (file.endsWith('package.json')) {
        throw gone
      }
      return true
    } },
  })
  await io(arb, true)
  t.ok(fs.lstatSync(resolve(arb.path, 'node_modules/link')).isSymbolicLink())
  t.ok(fs.statSync(resolve(arb.path, 'node_modules/z')).isDirectory())
  const error = new Error('unexpected')
  const broken = inject('arb-reify-sweep.cjs', {
    'node:fs/promises': { readdir: async () => { throw error } },
  })
  t.equal(await broken(arb, true).catch(e => e), error)
})

t.test('external file targets do not own project cleanup directories', async t => {
  const stale = { node_modules: { stale: { 'package.json': '{}', marker: 'untouched' } } }
  const base = t.testdir({ external: stale, project: { '..internal': stale } })
  const fsChildren = ['external', 'project/..internal'].map(name => ({ name, path: resolve(base, name) }))
  const arb = { path: resolve(base, 'project'), idealTree: { children: [], fsChildren },
    options: { workspaces: ['external', 'project/..internal'] } }
  const marker = resolve(base, 'external/node_modules/stale/marker')
  await sweep(arb, true)
  t.equal(fs.readFileSync(marker, 'utf8'), 'untouched')
  t.same(fs.readdirSync(resolve(arb.path, '..internal/node_modules')), [])
  arb.options.workspaces = []
  await sweep(arb, true)
  t.equal(fs.readFileSync(marker, 'utf8'), 'untouched')
})
