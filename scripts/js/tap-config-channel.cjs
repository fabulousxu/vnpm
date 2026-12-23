'use strict'

const t = require('tap')
const clientPath = require.resolve('../vnpm-adapter/workspaces/config-client.cjs')
const config = require(clientPath)
const { callSync } = require('../vnpm-adapter/workspaces/bridge.cjs')

const invoke = (fn, method, data) => {
  try {
    return { value: fn(method, data) }
  } catch (error) {
    return { name: error.name, code: error.code, message: error.message,
      type: error.constructor.name, details: { ...error } }
  }
}

t.test('pure configuration session uses the ordinary dispatcher and resets cleanly', t => {
  const before = process.listenerCount('beforeExit')
  const names = ['catalog', 'descriptions', 'semver', 'selection', 'store',
    'fields', 'flags', 'exclusive', 'register', 'global', 'environment', 'unknown',
    'export', 'project', 'projection', 'help', 'definition', 'replace', 'agent', 'list']
  for (const name of names) {
    const method = 'config.' + name
    const actual = invoke(config.call, method, null)
    t.not(actual.code, 'EAPIMETHOD')
    t.strictSame(actual, invoke(callSync, method, null))
  }
  t.equal(process.listenerCount('beforeExit'), before + 1)
  delete require.cache[clientPath]
  t.equal(require(clientPath), config)
  for (const method of ['config.discover', 'config.save', 'exec.plan', 'arb.paths', 'unknown']) {
    t.throws(() => config.call(method, null), { code: 'EAPIMETHOD' })
  }
  t.throws(() => config.call('config.exclusive', ['cli', 'a', 'b', false, false]), TypeError)
  const data = [['npm_config_abc', false], ['other', false]]
  const result = config.call('config.environment', data)
  t.strictSame(result, ['abc', null])
  result.pop()
  t.strictSame(config.call('config.environment', data), ['abc', null])
  config.close()
  t.equal(process.listenerCount('beforeExit'), before)
  t.strictSame(config.call('config.environment', []), [])
  config.close()
  t.equal(process.listenerCount('beforeExit'), before)
  t.end()
})
