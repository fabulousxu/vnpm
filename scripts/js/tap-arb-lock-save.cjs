'use strict'

const t = require('tap')
const fs = require('node:fs')
const { join } = require('node:path')
const Shrink = require('../vnpm-adapter/workspaces/arborist/lib/shrinkwrap.js')

t.test('missing, empty and active yarn lock values and update in place', async t => {
  const path = t.testdir()
  const s = await Shrink.load({ path })
  t.strictSame(await s.save(), [undefined, null])
  const first = fs.statSync(s.filename)
  s.yarnLock = { entries: new Map(), toString: () => 'data\n' }
  t.strictSame(await s.save(), [undefined, 0])
  t.notOk(fs.existsSync(join(path, 'yarn.lock')))
  s.yarnLock.entries.set('dep', {})
  t.strictSame(await s.save(), [undefined, undefined])
  t.equal(fs.readFileSync(join(path, 'yarn.lock'), 'utf8'), 'data\n')
  t.equal(fs.statSync(s.filename).ino, first.ino)
})

t.test('preserve unrelated objects and refuse nonregular destinations', async t => {
  const path = t.testdir({ 'node_modules': { '.package-lock.json': { file: 'kept' } } })
  const s = await Shrink.reset({ path, hiddenLockfile: true })
  await t.rejects(s.save(), { code: 'EUNSAFEFILE' })
  t.equal(fs.readFileSync(join(s.filename, 'file'), 'utf8'), 'kept')
  s.filename = join(path, 'node_modules', 'real.json')
  await s.save()
  t.equal(JSON.parse(fs.readFileSync(s.filename)).lockfileVersion, 3)
  const other = await Shrink.reset({ path })
  fs.symlinkSync(s.filename, other.filename)
  await t.rejects(other.save(), { code: 'EUNSAFEFILE' })
  t.ok(fs.lstatSync(other.filename).isSymbolicLink())
})
