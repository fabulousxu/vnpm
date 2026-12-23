'use strict'

const t = require('tap')
const { resolve, delimiter } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const runner = require('../vnpm-adapter/workspaces/arb-rebuild-script.cjs')
const trash = Symbol.for('trashList')
const make = (path, install = 'printf "ok"') => {
  const node = {
    name: '@scope/sample', path, location: 'node_modules/@scope/sample', package: { scripts: { install } },
    devOptional: true, binPaths: [], edgesIn: new Set(), edgesOut: new Map(),
  }
  node.target = node
  return node
}

t.test('pipe and optional rejection leave complete, distinct records', async t => {
  const base = t.testdir({ '@scope': { sample: {} } })
  const path = resolve(base, '@scope/sample')
  const arb = new Arborist({ path: base, offline: true })
  const pkg = make(path, 'printf "out"; printf "err" >&2')
  pkg.isInStore = true
  const task = (items, handleOptionalFailure = false) =>
    runner(arb, { queues: { install: items }, handleOptionalFailure }, 'install')
  await task([])
  await task([pkg, { isLink: true, target: pkg }])
  t.equal(arb.scriptsRun.size, 1)
  const [record] = arb.scriptsRun
  t.equal(record.cmd, pkg.package.scripts.install)
  t.equal(record.pkg, pkg.package)
  t.equal(record.env.npm_package_dev_optional, '1')
  t.equal(record.env.NODE_PATH, [base, process.env.NODE_PATH].filter(Boolean).join(delimiter))
  t.equal(record.stdout, 'out')
  t.equal(record.stderr, 'err')
  const bad = make(path, 'exit 7')
  await t.rejects(task([bad]), { code: 7 })
  t.equal(arb[trash].size, 0)
  bad.optional = true
  await task([bad], true)
  t.ok(arb[trash].has(path))
  await task([bad])
  t.equal(arb.scriptsRun.size, 1)
})

t.test('foreground commands consume a single slot and preserve missing args', async t => {
  const base = t.testdir()
  const items = [make(resolve(base, 'a')), make(resolve(base, 'b'))]
  const arb = new Arborist({ path: base, foregroundScripts: true, scriptShell: '/bin/sh' })
  const order = []
  const run = inject('arb-rebuild-script.cjs', {
    'run-script.cjs': async ({ pkg, path, scriptShell, stdio, env }) => {
      const i = items.findIndex(item => item.package === pkg)
      t.equal(stdio, 'inherit')
      t.equal(scriptShell, '/bin/sh')
      t.equal(path, items[i].path)
      t.equal(env.npm_package_json, resolve(path, 'package.json'))
      order.push(i)
      await new Promise(resolve => setImmediate(resolve))
      order.push(i)
      return { code: 0, signal: null }
    },
  })
  await run(arb, { queues: { install: items } }, 'install')
  t.strictSame(order, [0, 0, 1, 1])
  t.strictSame([...arb.scriptsRun].map(r => r.cmd), [undefined, undefined])
})
