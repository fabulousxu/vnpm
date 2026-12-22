'use strict'

const assert = require('node:assert/strict')
const { dirname, resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const current = '../../workspaces/arborist/lib/debug.js'
const native = require(current)
const { callSync } = require('../../workspaces/bridge.cjs')

const tests = async (compare, protect) => {
  const initial = process.cwd()
  const setting = ['ARBORIST_DEBUG', 'NODE_DEBUG', 'npm_package_name', 'npm_lifecycle_event']
  const tty = Object.getOwnPropertyDescriptor(process.stderr, 'isTTY')
  const capture = (lib, events, args, local, color, logs) => {
    const file = lib === native ? require.resolve(current) : old.resolve('@npmcli/arborist/lib/debug.js')
    const saved = setting.map(k => process.env[k])
    const apply = (value, i) => {
      if (value === undefined) {
        delete process.env[setting[i]]
      } else {
        process.env[setting[i]] = value
      }
    }
    const error = console.error
    const entry = require.cache[file]
    try {
      delete require.cache[file]
      args.forEach(apply)
      if (local) {
        process.chdir(resolve(dirname(file), '..'))
      }
      Object.defineProperty(process.stderr, 'isTTY', { configurable: true, value: color })
      console.error = (...line) => events.push(line)
      const debug = require(file)
      assert.equal(debug.log.length, 0)
      for (const message of logs) {
        debug.log(...message)
      }
      const calls = []
      const answer = debug(() => { calls.push(1); return 42 })
      if (calls.length) {
        assert.throws(() => debug(() => { throw Error('callback') }), /callback/)
      }
      return [debug.length, calls, answer]
    } finally {
      console.error = error
      process.chdir(initial)
      saved.forEach(apply)
      delete process.stderr.isTTY
      if (tty) {
        Object.defineProperty(process.stderr, 'isTTY', tty)
      }
      require.cache[file] = entry
    }
  }
  for (const flag of [undefined, '', '0', '1', 'true']) {
    for (const token of ['', 'arborist', 'node,arborist-x', '_arborist', 'arborist_1',
      'xarborist', 'Arborist', 'é.arborist!', 'éArborist', 'éArboristARBORIST', '字符arborist字']) {
      for (const [pkg, stage] of [['other', 'test'], ['@npmcli/arborist', 'snap'],
        ['@npmcli/arborist', 'test'], ['@npmcli/arborist', 'install']]) {
        for (const dir of [false, true]) {
          await compare((lib, events) => capture(lib, events, [flag, token, pkg, stage], dir, false, []))
        }
      }
    }
  }
  const messages = [[], ['test'], [null], [12], ['name', 'one\ntwo\n\nthree'],
    ['a\nb', '  hello    '], ['title', ' %d %s %j', 2, '世界', { x: 1 }], ['p', ' \ufeff\n\r y\t '],
    ['msg', [1, undefined, null]], ['foo', { x: 1 }, 2], ['\n'], ['   '], [Symbol('s'), true]]
  for (const color of [true, false]) {
    for (const flag of ['1', '0']) {
      for (const msg of messages) {
        await compare((lib, events) =>
          capture(lib, events, [flag, '', '', ''], false, color, [msg]))
      }
    }
  }
  for (const data of [null, [], ['enabled', '', '', '', '', '1'], ['log', 3, 't', '', true]]) {
    const result = await protect(() => callSync('arb.debug', data))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-debug', 'debug', native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
