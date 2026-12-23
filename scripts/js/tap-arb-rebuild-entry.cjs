'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const sample = { name: 'sample', version: '1.0.0', bin: 'cli', scripts: { install: 'printf installed' } }
const project = { name: 'project', version: '1.0.0', dependencies: { sample: '1' } }
const fixture = (t, pkg = sample) => t.testdir({
  'package.json': JSON.stringify(project),
  node_modules: { sample: { 'package.json': JSON.stringify(pkg), cli: '#!/bin/sh\r\nprintf "ok"\r\n' } },
})

t.test('default selection loads the tree, links a command and runs the installed manifest', async t => {
  const path = fixture(t)
  const arb = new Arborist({ path, offline: true, allowScripts: { sample: true } })
  const command = resolve(path, 'node_modules/.bin/sample')
  t.notOk(arb.actualTree)
  t.equal(await arb.rebuild(), undefined)
  const node = arb.actualTree.children.get('sample')
  t.equal(arb.scriptsRun.size, 1)
  const [record] = arb.scriptsRun
  t.equal(record.pkg, node.package)
  t.equal(record.stdout, 'installed')
  t.equal(record.cmd, sample.scripts.install)
  t.equal(fs.readlinkSync(command), '../sample/cli')
  t.equal(fs.readFileSync(command, 'utf8'), '#!/bin/sh\nprintf "ok"\r\n')
  t.ok(fs.statSync(command).mode & 0o111)
  await arb.rebuild({ nodes: [] })
  t.equal(arb.scriptsRun.size, 2)
  const other = new Arborist({ path, offline: true })
  await other.rebuild({ nodes: [] })
  t.equal(other.scriptsRun.size, 0)
  t.notOk(other.actualTree)
})

t.test('review and early return precede execution and linking', async t => {
  const path = fixture(t)
  const strict = new Arborist({ path, offline: true, strictAllowScripts: true })
  // Upstream test/arborist/rebuild.js checks ESTRICTALLOWSCRIPTS.
  const error = await strict.rebuild().catch(err => err)
  t.type(error, Error)
  t.not(error.code, 'EUNREVIEWEDSCRIPTS')
  t.equal(error.code, 'ESTRICTALLOWSCRIPTS')
  t.equal(error.message, '--strict-allow-scripts: 1 package(s) have install scripts not covered by allowScripts:\n' +
    '  sample@1.0.0 (install: printf installed)\n' +
    'Review the listed scripts and update the applicable install-script policy before retrying.')
  t.equal(strict.scriptsRun.size, 0)
  t.notOk(fs.existsSync(resolve(path, 'node_modules/.bin')))
  const ignore = new Arborist({ path, offline: true, ignoreScripts: true, binLinks: false })
  await ignore.rebuild()
  t.notOk(ignore.actualTree)
  t.equal(ignore.scriptsRun.size, 0)
})

t.test('a failed optional install records the path only when requested', async t => {
  const path = fixture(t, { ...sample, scripts: { install: 'exit 5' } })
  const arb = new Arborist({ path, offline: true, allowScripts: { sample: true } })
  const node = (await arb.loadActual()).children.get('sample')
  node.optional = true
  await arb.rebuild({ nodes: [node], handleOptionalFailure: true })
  t.equal(arb.scriptsRun.size, 0)
  t.equal(node.inert, true)
  t.ok(arb[Symbol.for('trashList')].has(node.path))
})
