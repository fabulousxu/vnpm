'use strict'

const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const errors = require('../../workspaces/config/lib/errors.js')
const tag = '@npmcli/config/lib/errors.js'

const tests = async (compare, protect) => {
  const construct = async (problems, fails = false) => {
    const r = await compare(tag, ({ ErrInvalidAuth }) => {
      const error = new ErrInvalidAuth(problems)
      assert.ok(error instanceof Error)
      assert.equal(error.problems, problems)
      assert.equal(error.code, 'ERR_INVALID_AUTH')
      return [error, error.name, error.message, error.constructor.name, Object.keys(error)]
    })
    assert.equal(!!r.state.error, fails)
  }
  for (const where of ['global', 'user', 'project', 'custom', undefined, 0]) {
    for (const key of ['_auth', 'x\ny', '`', false, undefined, { id: 3 }]) {
      const a = { action: 'delete', where, key }
      const b = { action: 'rename', where, from: key, to: '//fixture.invalid/:x' }
      await construct([a])
      await construct([b, a, {}, b])
      await construct([, a, b, ,])
    }
  }
  await construct([])
  for (const problems of [null, undefined, 1, {}, 'x', [null], [{ action: 'delete', key: Symbol('x') }]]) {
    await construct(problems, true)
  }
  for (const data of [null, [[]], [[false]], ['wrong']]) {
    const r = await protect(tag, () => call('config.authError', data))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-errors.jsonl', { [tag]: errors }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
