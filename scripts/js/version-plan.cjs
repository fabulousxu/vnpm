'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { inspect } = require('node:util')
const { call } = require('../../workspaces/bridge.cjs')
const { plan, command } = require('../../workspaces/version.cjs')

const local = createRequire(resolve(process.argv[2], 'workspaces/libnpmversion/package.json'))
const inject = (name, exports) => {
  const id = local.resolve(name)
  require.cache[id] = { id, loaded: true, exports }
}

let events
let description
const git = {
  is: async () => true,
  isClean: async opts => {
    if (opts.state === 'missing') {
      throw Object.assign(new Error('no git'), { code: 'ENOGIT' })
    }
    return opts.state === 'clean'
  },
  spawn: async args => {
    if (args[0] === 'describe') {
      assert.deepEqual(args, ['describe', '--tags', '--abbrev=0', '--match=*.*.*'])
      return { stdout: description + '\n' }
    }
    return args
  },
}
inject('@npmcli/git', git)
inject('@npmcli/run-script', async opts => events.push([opts.event, opts.env]))
inject('proc-log', { log: { verbose: () => events.push('git'), warn: (...args) => events.push(args) } })
inject('./lib/write-json.js', async name => events.push(name.endsWith('package.json') ? 'save' : 'lock'))
inject('./lib/read-json.js', async () => { throw new Error('no lock') })

const version = local('./lib/version.js')
const enforce = local('./lib/enforce-clean.js')
const retrieve = local('./lib/retrieve-tag.js')
const gitActions = { commit: local('./lib/commit.js'), tag: local('./lib/tag.js') }

let total = 0
let errors = 0
let success = 0
const outcome = async (fn, requested) => {
  try {
    return { value: await fn() }
  } catch (e) {
    if (Object.hasOwn(e, 'requested')) {
      assert.equal(e.requested, requested)
    }
    return { error: e.name, message: e.message, ...e }
  }
}
const compare = (before, after, sample) => {
  assert.deepStrictEqual(after, before, inspect({ sample, before, after }, { depth: 8 }))
  if (before.error) {
    ++errors
  } else {
    ++success
  }
  ++total
}

const decide = async (current, requested, preid, allowSameVersion, ignoreScripts) => {
  const pkg = { version: current }
  const opts = { pkg, preid, allowSameVersion, ignoreScripts, path: './x' }
  events = []
  description = 'Release-2.3.4-beta.2+build'
  const before = await outcome(() => version(requested, opts), requested)
  const after = await outcome(() =>
    plan(requested, { ...opts, pkg: { version: current } }, async () => '2.3.4-beta.2'), requested)
  if (!before.error) {
    before.value = {
      next: before.value, steps: events.map(e => Array.isArray(e) ? e[0] : e),
      env: { npm_old_version: current || '0.0.0', npm_new_version: before.value },
    }
    for (const e of events) {
      if (Array.isArray(e)) {
        assert.deepEqual(e[1], before.value.env)
      }
    }
  } else {
    assert.deepEqual(events, [])
  }
  compare(before, after, { current, requested, preid, allowSameVersion, ignoreScripts })
}

const main = async () => {
  const releases = ['major', 'minor', 'patch', 'premajor', 'preminor', 'prepatch', 'pre', 'prerelease',
    'release', 'from-git', 'v1.2.3', '=v1.2.3+foo', '  001.002.3-rc.0123   ', 'x', '1', '1.2', '']
  const currents = ['1.2.3', '1.2.3-alpha.1', '  =v2.3.4-beta.2+meta  ', 'aaa', '01.02.3', undefined,
    '1.0.0-rc.1.5+build', '9007199254740991.0.0', false, true, 1, []]
  const ids = [undefined, 'alpha', 'rc.1', '1', '', '!', 42, true, '0beta']
  let i = 0
  for (const current of currents) {
    for (const requested of releases) {
      for (const [allow, ignore] of [[false, true], [true, false], [false, false]]) {
        await decide(current, requested, ids[i++ % ids.length], allow, ignore)
      }
    }
  }
  for (const requested of [undefined, null, 1, 42n, true, ['1.2.3'], {}, Symbol('version'),
    Object.create(null), { toJSON () { throw new Error('not data') } }]) {
    await decide('1.2.3', requested, '', false, false)
  }
  for (const name of ['commit', 'tag']) {
    for (const message of ['release %s', '%%%s! %s %s', '中文\n10']) {
      for (let bits = 0; bits < 16; bits++) {
        const options = {
          allowSameVersion: !!(bits & 1), commitHooks: !!(bits & 2), message,
          signGitTag: !!(bits & 4), signGitCommit: !!(bits & 8), tagVersionPrefix: bits ? 'rev-' : undefined,
        }
        compare(await gitActions[name]('2.0.0-pre.4', options), await command(name, '2.0.0-pre.4', options),
          { name, options })
      }
    }
  }
  for (const force of [true, false]) {
    for (const state of ['clean', 'dirty', 'missing']) {
      events = []
      const before = await outcome(async () => [await enforce({ state, force }), events[0]?.slice(1) || []])
      if (events.length) {
        assert.equal(events[0][0], 'version')
      }
      compare(before, await outcome(() => call('version.permission', [state, force])), state)
    }
  }
  for (description of ['v1', '   1.2  ', 'release-1.2.3+build', 'no semver', 'has "quotes"\n',
    '2.3.4-beta.1', 'next-1.0.0-01', '4.9.0-rc.8+meta', '9007199254740992.0.0', '01.02.03', '']) {
    compare(await outcome(() => retrieve()), await outcome(() => call('version.coerce', description.trim())),
      description)
  }
  console.log(JSON.stringify({ total, success, errors }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
