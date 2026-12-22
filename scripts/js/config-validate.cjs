'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { writeFileSync } = require('node:fs')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const candidate = require('../../workspaces/config/lib/index.js')
const originalErrors = require('node:module').createRequire(resolve(process.argv[2], 'package.json'))(
  '@npmcli/config/lib/errors.js')
const errors = require('../../workspaces/config/lib/errors.js')
const tag = '@npmcli/config'
const root = process.cwd()
const uri = 'https://example.invalid/a/'
const base = '//example.invalid/a/:'
const fields = ['_authtoken', '-authtoken', '_auth', '_authToken', 'username', '_password',
  'email', 'certfile', 'keyfile']
const where = ['global', 'user', 'project']
const dump = c => [...c.data].map(([name, row]) => [name, row.valid,
  Object.entries(row.raw), Object.entries(row.data)])
const create = (Config, loaded = true) => {
  const c = new Config({ npmPath: root, cwd: root, env: { HOME: root, PREFIX: root, MOCK: 'replacement' },
    argv: [], excludeNpmCwd: true, setEnvs: false, shorthands: {}, warn: false,
    definitions: { registry: { type: Config.typeDefs.url.type, default: uri },
      userconfig: { type: String, default: resolve('user') }, n: { type: Number },
      tag: { type: ['a', 'b'] }, umask: { type: Config.typeDefs.Umask.type } } })
  return loaded ? c.load().then(() => c) : c
}

const validate = (c, effects) => {
  try {
    const result = c.validate()
    effects.push(['success', result])
    return []
  } catch (err) {
    assert.equal(err.code, 'ERR_INVALID_AUTH')
    assert.ok(err instanceof (c.constructor === candidate ? errors : originalErrors).ErrInvalidAuth)
    effects.push([err.constructor.name, err.name, err.message, Object.entries(err)])
    return err.problems
  }
}

const tests = async (compare, protect) => {
  for (const method of ['validate', 'repair']) {
    await compare(tag, C => create(C, false)[method]())
  }
  for (const layer of [...where, 'cli', 'env', 'builtin', 'bad']) {
    for (const [key, val] of [['n', '1'], ['n', 'no'], ['n', false], ['tag', 'c'], ['umask', '08'],
      ['umask', 512], ['registry', 'xyz'], ['n', {}]]) {
      await compare(tag, async (C, opts, effects) => {
        const c = await create(C)
        if (layer !== 'bad') {
          c.set(key, val, layer)
        }
        effects.push(dump(c))
        effects.push([c.valid, c.valid])
        const result = c.validate(layer)
        return [result, c.valid, dump(c)]
      })
    }
  }
  for (let mask = 0; mask < 512; mask++) {
    await compare(tag, async (C, opts, effects) => {
      const c = await create(C)
      const layer = where[mask % 3]
      for (const [i, key] of fields.entries()) {
        if (mask & (1 << i)) {
          c.set(key, 'synthetic-' + key, layer)
        }
      }
      const problems = validate(c, effects)
      if (mask & 1) {
        c.repair(problems)
      } else {
        c.repair()
      }
      return [dump(c), c.validate(), c.valid, dump(c)]
    })
  }
  for (const layer of [...where, 'cli', 'env', 'builtin']) {
    for (const existing of ['current', null, '', false]) {
      await compare(tag, async (C, opts, effects) => {
        const c = await create(C)
        c.set(base + 'email', existing, layer)
        for (const name of where) {
          c.set('email', name + '@example.invalid', name)
          c.set('certfile', 'certificate', name)
        }
        const issues = validate(c, effects)
        c.repair(issues)
        return [c.get(base + 'email'), c.find(base + 'email'), dump(c)]
      })
    }
  }
  writeFileSync(resolve('user'), '_authToken=${MOCK}\nusername=${MOCK}\n_password=${MOCK}\n')
  for (const fromList of [true, false]) {
    await compare(tag, async (C, opts, effects) => {
      const c = await create(C)
      effects.push(dump(c))
      const issues = validate(c, effects)
      c.repair(fromList ? issues : undefined)
      assert.equal(c.get(base + '_authToken'), '${MOCK}')
      return [c.validate(), dump(c)]
    })
  }
  for (const [key, args] of [['moves', [1, []]], ['auth', [0, [false], [['env', 's', []]],
    [['user', 's', []]], [['user', 's', Array(9).fill(1)]]]]]) {
    for (const arg of args) {
      const r = await protect(tag, () => call('config.' + key, arg))
      assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
    }
  }
}

runCases('config-validate.jsonl', { [tag]: candidate }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
