'use strict'

const t = require('tap')
const fs = require('node:fs')
const { join } = require('node:path')
const { execFileSync } = require('node:child_process')
const version = require('../vnpm-adapter/workspaces/libnpmversion')
const git = require('../vnpm-adapter/workspaces/git.cjs')
const { plan } = require('../vnpm-adapter/workspaces/version.cjs')
const child = require('../vnpm-adapter/workspaces/child.cjs')

t.test('real locally authored tag and commits', async t => {
  const path = t.testdir({
    'package.json': JSON.stringify({ name: 'a', version: '1.0.0', scripts: { version: 'echo script > out' } }),
    'package-lock.json': '{"version":"1.0.0","packages":{"":{}}}',
  })
  const cmd = (...args) => execFileSync('git', args, { cwd: path }).toString().trim()
  cmd('init', '--quiet')
  cmd('config', 'user.email', 'fixture@localhost')
  cmd('config', 'user.name', 'Fixture')
  cmd('add', '.')
  cmd('commit', '-qm', 'initial')
  cmd('tag', 'release-2.0.0')
  t.equal(await version('from-git', { path }), '2.0.0')
  t.equal(cmd('log', '-1', '--format=%s'), 'v2.0.0')
  t.equal(fs.readFileSync(join(path, 'out'), 'utf8'), 'script\n')
  t.equal(await git.isClean({ cwd: path }), true)
  fs.appendFileSync(join(path, 'package.json'), '\n')
  await t.rejects(version('minor', { path }), /not clean/)
  t.equal(await version('minor', { path, force: true, ignoreScripts: true }), '2.1.0')
  t.equal(cmd('tag', '--list', 'v2.1.0'), 'v2.1.0')
  await t.rejects(git.spawn(['add', 'nonexistent'], { cwd: path }), {
    message: 'An unknown git error occurred', code: 128, stderr: "fatal: pathspec 'nonexistent' did not match any files",
  })
  await t.rejects(git.spawn(['ls-files', '--error-unmatch', 'nonexistent'], { cwd: path }), {
    message: 'The git reference could not be found', code: 1,
    stderr: /pathspec 'nonexistent' did not match any file\(s\) known to git/,
  })
  await t.rejects(git.spawn(['tag', 'v2.1.0'], { cwd: path }), /unknown git error/)
})

t.test('only connection failures may retry before the supplied limit', t => {
  const lost = new git.GitConnectionError('offline', 3)
  t.same([1, 2, 3, 4].map(n => lost.shouldRetry(n)), [true, true, false, false])
  for (const ErrorType of [git.GitUnknownError, git.GitPathspecError]) {
    t.equal(new ErrorType('local error').shouldRetry(1), false)
  }
  t.end()
})

t.test('no checkout or git, object identity and argument types', async t => {
  const path = t.testdir()
  const pkg = { _id: 'p@1', version: '1.0.0' }
  t.equal(await version('patch', { path, pkg }), '1.0.1')
  t.equal(pkg.version, '1.0.1')
  t.notOk(Object.hasOwn(pkg, '_id'))
  await t.rejects(version('patch', { path, pkg: { version: 2 } }), TypeError)
  await t.rejects(version({}, { path, pkg }), /Invalid version/)
  await t.rejects(plan('from-git', { pkg }, async () => '1.0.1'), /not changed/)
  const id = require.resolve('../vnpm-adapter/workspaces/git.cjs')
  const saved = require.cache[id]
  const sync = child.which.sync
  delete require.cache[id]
  child.which.sync = () => null
  const disabled = require(id)
  require.cache[id] = saved
  child.which.sync = sync
  await t.rejects(disabled.spawn(['status'], {}), { code: 'ENOGIT' })
  t.equal(typeof await git.is({}), 'boolean')
})

t.test('manifest add errors propagate', async t => {
  const path = t.testdir({ 'package.json': '{"version":"1.0.0"}' })
  const save = { ...git }
  t.teardown(() => Object.assign(git, save))
  git.is = async () => true
  git.isClean = async () => true
  git.spawn = async () => { throw new Error('cannot add') }
  await t.rejects(version('major', { path }), /cannot add/)
  t.equal(JSON.parse(fs.readFileSync(join(path, 'package.json'))).version, '2.0.0')
})
