'use strict'

const t = require('tap')
const inject = require('./fixtures/vnpm-inject.cjs')
const root = '../vnpm-adapter/workspaces/'
const config = root + 'config/lib/'
const Config = require(config)
const mask = require(config + 'umask.js')
const replace = require(config + 'env-replace.js')
const setEnvs = require(config + 'set-envs.js')
const fields = require(root + 'config-field.cjs')
const validation = require(root + 'config-validation.cjs')
const { ErrInvalidAuth } = require(config + 'errors.js')

t.test('type dispatch and nested field batches', async t => {
  t.equal(mask.parse(11.4), 11)
  t.ok(Number.isNaN(mask.parse(NaN)))
  t.throws(() => mask.parse(-1), /invalid umask/)
  t.throws(() => mask.parse(false), /invalid umask/)
  t.throws(() => replace(null, {}), TypeError)
  t.throws(() => replace(3, {}), TypeError)
  t.equal(replace(new String('${k}'), { k: 'ok' }), 'ok')
  const values = ['v']
  let reads = 0
  Object.defineProperty(values, 0, { get () { reads++; return Boolean } })
  const opts = { types: { a: Number, b: String, z: values }, platform: 'linux', env: {} }
  const pairs = [['a', '1'], ['b', 's'], ['z', 'false']]
  const parse = require(config + 'parse-field.js')
  fields.batch(opts, pairs, () => {
    t.equal(reads, 0)
    t.equal(parse('1', 'a', opts), 1)
    fields.batch(opts, pairs, () => {
      t.equal(parse('s', 'b', opts), 's')
    })
    t.equal(parse('1', 'a', opts), 1)
    t.equal(parse('false', 'z', opts), false)
    t.equal(reads, 1)
  })
  const fail = Object.assign(new Error('bad frame'), { code: 'EAPIPROTOCOL' })
  const broken = inject('config/lib/umask.js', { 'bridge.cjs': { callSync: () => { throw fail } } })
  t.throws(() => broken.validate({}, 'm', '123'), fail)
  const field = inject('config-field.cjs', { 'config/lib/umask.js': broken })
  t.throws(() => field.convert(['mask', ['123']], {}), fail)
})

t.test('non-string keys and exception propagation', async t => {
  const dir = t.testdir()
  const create = () => new Config({ cwd: dir, npmPath: dir, argv: [], setEnvs: false,
    definitions: { userconfig: { type: String, default: dir + '/user' }, tag: { type: String } },
    shorthands: {}, env: { HOME: dir, PREFIX: dir } })
  const c = create()
  await c.load()
  c.set('tag', 'x')
  t.equal(c.find(new String('tag')), 'cli')
  t.equal(c.find({ toString: () => 'missing' }), null)
  for (const error of [new SyntaxError('syntax'), new Error('unexpected')]) {
    const variant = create()
    Object.defineProperty(variant, 'npmPath', { get () { throw error } })
    if (error instanceof SyntaxError) {
      variant.loadDefaults()
      t.equal(variant.data.get('default').data['npm-version'], undefined)
    } else {
      t.throws(() => variant.loadDefaults(), error)
    }
  }
  t.throws(() => validation.repair({ validate () { throw new Error('different') } }), /different/)
  const events = []
  validation.repair({
    data: new Map([['user', {}]]), get: () => 'current', find: () => null,
    set: (...args) => events.push(args), delete: (...args) => events.push(args),
  }, [{ action: 'other' }, { action: 'rename', from: 'a', to: 'b', where: 'user' }])
  t.same(events, [['b', 'current', 'user'], ['a', 'user']])
  const problems = [{ action: 'other' }]
  const issue = new ErrInvalidAuth(problems)
  t.equal(issue.problems, problems)
  t.match(issue.message, /^Invalid auth configuration found: \n/)
  const env = {}
  setEnvs({ env, defaults: { list: ['a'] }, definitions: {}, list: [{ list: ['b'] }, {}] })
  t.equal(env.npm_config_list, 'b')
  const shared = {}
  const values = () => ({ list: ['a', 'b'] })
  setEnvs({ env: shared, defaults: values(), definitions: {}, list: [values(), values()] })
  t.notOk(Object.hasOwn(shared, 'npm_config_list'))
})

t.test('catalogue construction and dispatch checks', async t => {
  const Definition = require(config + 'definitions/definition.js')
  const def = new Definition('key', { default: null, description: 'nested', usage: 'given',
    typeDescription: 'custom', type: [String] })
  t.equal(def.typeDescription, 'custom')
  const nested = new Definition('nested', { default: 1, description: '', type: [[Boolean, String], Date] })
  t.equal(nested.typeDescription, 'Boolean or String or Date')
  const bad = { rows: [['unknown', { type: String, flatten: 'special', default: 0, description: '' }]] }
  t.throws(() => require(root + 'config-definitions.cjs').create(bad), /Unknown config mapping/)
  const { bind, projections } = require(root + 'config-projection.cjs')
  t.throws(() => bind(['bad'])('key', {}, {}), /Unknown config projection/)
  const out = {}
  projections([]).flatten('new-key', { 'new-key': 'v' }, out)
  t.same(out, { newKey: 'v' })
  const dir = t.testdir({ empty: '' })
  bind(['file', 'ca'])('cafile', { cafile: dir + '/empty' }, out)
  t.notOk(Object.hasOwn(out, 'ca'))
  const agent = require(root + 'config-agent.cjs')
  agent.bind('user-agent', {})('user-agent', { 'user-agent': { replace: () => 'obj' } }, out)
  t.equal(out.userAgent, 'obj')
  t.equal(agent.bind('other', {}), undefined)
  const broken = inject('config-catalog.cjs', { 'config/catalog.json': { entries: [['no-such-key', {}]] } })
  t.throws(() => broken(), /Missing configuration default/)
  const alternate = resolve => inject('config-catalog.cjs', { 'node:module': { createRequire: () => ({ resolve }) } })
  t.throws(() => alternate(() => '/wrong')(), /Expected the pinned node-gyp/)
  t.throws(() => alternate(() => { throw new Error('uncaught') })(), /uncaught/)
})
