'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { membership } = require('../../workspaces/membership.cjs')
const local = createRequire(resolve(process.argv[2], 'package.json'))

// Execute the original public methods with a recording transport, never
// substituting their validation, parameter expansion or endpoint builders.
let call
const record = reply => (path, options) => {
  call = { path, options, reply }
  return Promise.resolve({})
}
const fetch = record('ignore')
fetch.json = record('json')
fetch.json.stream = (path, selector, options) => {
  if (selector === '*') {
    assert.deepEqual(options.mapJSON('role', ['key']), ['key', 'role'])
    delete options.mapJSON
    call = { path, options, reply: 'pairs' }
  } else {
    assert.equal(selector, '.*')
    call = { path, options, reply: 'items' }
  }
  return { collect: async () => [] }
}
const id = local.resolve('npm-registry-fetch')
require.cache[id] = { id, loaded: true, exports: fetch }
const libs = { org: local('libnpmorg'), team: local('libnpmteam') }
const options = { headers: { accept: 'original' }, scope: 'other', query: 'query',
  description: 'describe / 中文', cache: null, body: { previous: true }, method: 'POST' }
let count = 0
let errors = 0
let guards = 0
const failed = e => ({ name: e.name, code: e.code, message: e.message })
const check = async (name, args, guard = false) => {
  const [lib, fn] = name.split('.')
  let left
  let right
  call = null
  try {
    await libs[lib][fn](...args)
    left = call
  } catch (error) {
    left = failed(error)
    ++errors
  }
  try {
    right = membership(name, args)
  } catch (error) {
    right = failed(error)
  }
  if (guard) {
    assert(left.path.split('/').some(s => s === '.' || s === '..'))
    assert.equal(right.code, 'EINVALIDPATH')
    ++guards
  } else {
    assert.deepStrictEqual(right, left, name + ' #' + count + '\n' +
      require('node:util').inspect({ args, left, right }, { depth: 5 }))
  }
  ++count
}

async function main () {
  const orgs = ['test', '@fo/o', 'team:name', 'a/b #c', '中文', '@', '', '@one:two',
    'a&b', 'a?b', '%2f', 'a@b', '\t', 'a+b', '.__proto__', 'constructor', '@@team',
    '!$^|[x]', '()', '🎁', '😀@foo:team', '@a\nb']
  const users = ['ana', '@bob', '@@x', '', 'member:1', '新', 'user name']
  const roles = ['admin', 'other', '', null, undefined, { description: 'opt' }, { registry: 'mock' }]
  for (const scope of orgs) {
    for (const opts of [{}, options]) {
      await check('org.ls', [scope, opts])
      await check('team.lsTeams', [scope, opts])
      for (const name of ['team.create', 'team.destroy', 'team.lsUsers']) {
        await check(name, [scope + ':a:b', opts])
      }
      for (const user of users) {
        await check('org.rm', [scope, user, opts])
        await check('team.add', [user, scope + ':a', opts])
        await check('team.rm', [user, scope + ':b', opts])
        await check('org.set', [scope, user, roles[(count >>> 1) % roles.length], opts])
      }
    }
  }

  const invalid = [[], 42, null, undefined, { callee: true }, Symbol('x'), false, {}, new Error('bad'),
    () => 1, 4n, Object.create(null), 'bad', '', 'org:', ':team', 'a:b\nc', 'a:b\u2028c']
  for (const value of invalid) {
    for (const args of [[value, 'user', 'role', options], ['org', value, null, options],
      ['org', 'u', value, options], ['org', 'u', value, {}], ['org', 'user', 'role', value]]) {
      // The wrappers receive a new default object for an omitted options argument.
      if (args[3] === undefined) {
        args[3] = {}
      }
      await check('org.set', args)
    }
    const opts = value === undefined ? {} : value
    await check('org.rm', [value, 'user', {}])
    await check('org.ls', ['a', opts])
    await check('team.lsUsers', [value, {}])
    await check('team.destroy', [value, options])
    await check('team.lsTeams', [value, {}])
    await check('team.create', ['a:b', opts])
    await check('team.add', [value, 'a:b', {}])
    await check('team.rm', ['a', value, {}])
  }
  await check('team.edit', [])
  for (const name of ['.', '..']) {
    await check('org.set', [name, 'member', 'admin', {}], true)
    await check('org.ls', ['@' + name, {}], true)
    await check('org.rm', ['@' + name, 'member', {}], true)
    await check('team.lsTeams', [name, {}], true)
    await check('team.add', ['a', 'org:' + name, {}], true)
    await check('team.destroy', [name + ':team', {}], true)
    await check('team.lsUsers', ['org:' + name, {}], true)
    await check('team.create', [name + ':team', {}], true)
    await check('team.rm', ['a', 'org:' + name, {}], true)
  }
  process.stdout.write(JSON.stringify({ count, errors, guards }))
}

main().catch(error => {
  console.error(error)
  process.exitCode = 1
})
