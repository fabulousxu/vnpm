'use strict'

const assert = require('node:assert/strict')
const { runCases, shape } = require('./api-live.cjs')
const org = require('../../workspaces/libnpmorg')
const team = require('../../workspaces/libnpmteam')

const plan = [
  ['org', 'set', ['@team', '@alice', 'developer'], { user: 'alice', role: 'developer' }],
  ['org', 'set', ['@team', '@alice'], { user: 'alice' }],
  ['org', 'rm', ['@team', '@alice'], null],
  ['org', 'ls', ['@team'], { a: 'admin', b: 'member', c: null }],
  ['team', 'create', ['@org:maintainers'], { name: 'maintainers' }],
  ['team', 'destroy', ['@org:maintainers'], null],
  ['team', 'add', ['@alice', '@org:maintainers'], { name: 'alice' }],
  ['team', 'rm', ['@alice', '@org:maintainers'], null],
  ['team', 'lsTeams', ['@org'], ['alpha', 'beta']],
  ['team', 'lsUsers', ['@org:maintainers'], ['alice', 'bob']],
]
const disabled = { method: 'PUT', headers: { 'x-check': 'live' }, otp: '123' }
const common = { description: 'example 描述', userAgent: 'client/test', query: { q: 'binary ?' },
  authType: 'web', npmSession: 'fake', npmCommand: 'check' }
const stream = new Set(['ls', 'lsTeams', 'lsUsers'])
const invoke = (name, args, options, mode) => (lib, opts, effects) => {
  const extra = typeof options === 'function' ? options(effects) : options
  const method = mode ? lib[name].stream : lib[name]
  return method(...args, { ...opts, ...extra })
}

async function check (compare, protect) {
  const responses = [[401, { error: 'auth' }], [404, 'missing'], [429, { message: 'rate' }],
    [500, 'bad server'], [200, 'not JSON'], [200, 'null']]
  for (const [lib, name, args, body] of plan) {
    const ok = [body == null ? 204 : 200, body, { 'npm-notice': 'test' }]
    for (const mode of (stream.has(name) ? [false, true] : [false])) {
      for (const options of [{}, common, disabled, { forceAuth: { token: 'test-token' } }]) {
        const result = await compare(lib, invoke(name, args, options, mode), [ok])
        assert.equal(result.state.kind, mode ? 'stream' : 'promise')
        assert(!result.state.error)
      }
      for (const reply of responses) {
        const result = await compare(lib, invoke(name, args, {}, mode), [reply])
        if (reply[0] >= 400) {
          assert.equal(result.state.error.name, 'HttpErrorGeneral')
        }
      }
      const prompt = effects => ({ otpPrompt: async () => { effects.push('otp'); return '224466' } })
      const retried = await compare(lib, invoke(name, args, prompt, mode), [[401, 'one-time pass'], ok])
      assert.deepEqual(retried.effects, ['otp'])
      assert.equal(retried.requests[1].headers['npm-otp'], '224466')
      const guarded = await protect(lib, invoke(name, args, { offline: true }, mode))
      assert(guarded.state.error)
      assert.match(guarded.state.error.message, /cache/)
      const denied = await protect(lib, invoke(name, args, {}, mode), [[307, '', { location: '/other' }]])
      assert.equal(denied.state.error.message, 'Refusing registry redirect outside its credential scope')
    }
    for (const part of ['@x/y', '空 格', 'a%2Fb', 'a?b&c', 'x+y', 'x:y:more']) {
      const copy = [...args]
      const index = lib === 'org' ? 0 : copy.length - 1
      copy[index] = name === 'lsTeams' || lib === 'org' ? part : part + ':suffix'
      if (part === '空 格' && lib === 'team' && !stream.has(name)) {
        const invalid = await compare(lib, invoke(name, copy, {}, false))
        assert.equal(invalid.state.error.name, 'TypeError')
        assert.equal(invalid.state.error.message, '空 格 is not a legal HTTP header value')
        copy[index] = 'org:' + part
      }
      const encoded = await compare(lib, invoke(name, copy, {}, false), [ok])
      assert(!encoded.state.error)
    }
    const bad = [null, 0, false, Object.create(null), [], { callee: true }, Symbol('x'), undefined, new Error()]
    for (const value of bad) {
      const invalid = [...args]
      invalid[lib === 'org' ? 0 : args.length - 1] = value
      const failed = await compare(lib, invoke(name, invalid, {}, false))
      assert(failed.state.error)
      assert.equal(failed.state.kind, ['create', 'rm', 'destroy'].includes(name) && lib === 'team'
        ? 'promise' : 'sync')
    }
  }
  const edit = await compare('team', group => group.edit())
  assert.equal(edit.state.error.message, 'edit is not implemented yet')
  for (const reply of [{}, [], { q: 42, r: false }, { a: { x: 1 } }, '{"a":1,"a":2}', '[]', '{}']) {
    await compare('org', invoke('ls', ['x'], {}, false), [[200, reply]])
    await compare('org', invoke('ls', ['x'], {}, true), [[200, reply]])
  }
  for (const name of ['lsTeams', 'lsUsers']) {
    for (const mode of [true, false]) {
      const opts = effects => ({
        mapJSON (value, path) {
          effects.push([this.constructor.name, value, path])
          return value === 'drop' ? null : { value, path }
        },
      })
      await compare('team', invoke(name, ['team:sub'], opts, mode),
        [[200, ['a', 'drop', null, 'b', { name: 'nested' }]]])
    }
  }
  for (const [tag, name, arg, first, last] of [
    ['org', 'ls', 'x', '{"foo":"admin",', '"bar":"member"}'],
    ['team', 'lsUsers', 'x:y', '["foo",', '"bar"]'],
    ['team', 'lsTeams', 'x', '["foo",', '"bar"]'],
  ]) {
    const result = await compare(tag, invoke(name, [arg], {}, true), [[200, first, {}, last]])
    assert.equal(result.state.events.filter(([key]) => key === 'data').length, 2)
  }
  for (const [name, args] of [['set', ['c', 'd', 'admin']], ['ls', ['c']]]) {
    const proto = await protect('org', invoke(name, args, {}, false), [[200, '{"__proto__":{"x":"test"}}']])
    assert.equal(proto.state.result[0], name === 'ls' ? 'Roster' : 'MembershipDetail')
    assert.deepEqual(proto.state.result[1], [['__proto__', true, true, shape({ x: 'test' })]])
  }
}

runCases('membership.jsonl', { org, team }, check).catch(error => {
  console.error(error)
  process.exitCode = 1
})
