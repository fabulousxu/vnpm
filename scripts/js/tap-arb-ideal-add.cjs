'use strict'

const t = require('tap')
const { join } = require('node:path')
const { add, releaseAge } = require('../vnpm-adapter/workspaces/arb-ideal-add.cjs')
const resolved = Symbol.for('resolvedAdd')
const paths = Symbol.for('realpathCache')
const stats = Symbol.for('statCache')

t.test('named additions precede tags and resolved directory entries', async t => {
  const root = t.testdir({ project: {}, local: {}, link: t.fixture('symlink', 'local') })
  const path = join(root, 'project')
  const tree = { isWorkspace: true, target: { path }, package: {} }
  const before = new Date('2022-01-01')
  const arb = { [resolved]: [], [paths]: new Map(), [stats]: new Map(),
    options: { before, minReleaseAgeExclude: ['@s/*'] } }
  const calls = []
  const state = {
    manifest (spec, opts) {
      calls.push([spec.type, opts._isRoot, opts.before])
      return { name: spec.name || spec.type, version: '2.0.0' }
    },
  }
  const link = join(root, 'link')
  const job = add(arb, state, tree, {
    add: ['@s/p@beta', 'q@^1', link, 'r@file:' + join(root, 'r.tgz'), 't'],
  })
  t.strictSame(arb[resolved].map(s => s.name), ['q', 'r', 't'])
  await job
  t.strictSame(calls, [['tag', true, null], ['directory', true, before]])
  t.strictSame(arb[resolved].map(s => s.name), ['q', 'r', 't', '@s/p', 'directory'])
  t.ok(arb[resolved].every(s => s.tree === tree))
  t.strictSame(tree.package.dependencies, {
    '@s/p': '2.0.0', directory: 'file:../local', q: '^1', r: 'file:../r.tgz', t: '*',
  })
  t.equal(releaseAge({ options: {} }, { get name () { throw new Error('unread') } }), undefined)
  const entry = target => 'local@file:' + target
  const missing = join(root, 'missing')
  await add(arb, state, tree, { add: [entry(missing)] })
  t.equal(arb[resolved].at(-1).raw, entry(missing))
  const error = Object.assign(new Error('transport'), { code: 'EAPIPROTOCOL' })
  arb[paths] = { has () { throw error } }
  await t.rejects(add(arb, state, tree, { add: [entry(link)] }), error)
})
