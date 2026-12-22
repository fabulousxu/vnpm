'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const native = require('../../workspaces/arborist/lib/spec-from-lock.js')
const { call } = require('../../workspaces/arb-client.cjs')

const inspect = result => {
  const { hosted, ...rest } = result
  return [result.constructor.name, Reflect.ownKeys(result), result.toString(), JSON.stringify(result),
    rest, hosted && [hosted.type, hosted.default, hosted.user, hosted.project, hosted.toString()]]
}

const tests = async (compare, protect, contrast) => {
  const check = async fn => {
    const { state } = await compare(fn)
    assert.equal(state.error, undefined)
  }
  for (const version of [undefined, '', '1.0.0', false, 'file:p.tgz', 'npm:q@^2', 'github:u/p#main',
    'git://example.test/p#unknown:value', 'ftp:a', 'a b', null, true, {}, 0]) {
    for (const from of [undefined, 'latest', '^1', './from', 'git://test/q', 'bad from', {}]) {
      for (const resolved of [undefined, '', 'https://example.test/p.tgz', 'file:p.tgz', 'bad value', false]) {
        for (const integrity of [undefined, true, 'sha512-bad', '']) {
          await check((fn, effects) => {
            const lock = new Proxy({ version, from, resolved, integrity }, {
              get (data, key) { effects.push(key); return data[key] },
            })
            return inspect(fn('@org/p', lock, '/a'))
          })
        }
      }
    }
  }
  for (const name of ['p', undefined, '', 'bad value', null, false, true]) {
    for (const lock of [null, undefined, [], 2, 'test', { from: 'a' }, { resolved: '../b' },
      { version: 'github:org/p' }, { version: 'x', from: 'npm:sub@1' }]) {
      await check(fn => inspect(fn(name, lock)))
    }
  }
  for (const change of ['version', 'integrity', 'from', 'resolved']) {
    for (const nth of [1, 2, 3, 4]) {
      for (const replacement of ['error', undefined, '2.0.0', 'file:child.tgz', 'git://test/p']) {
        for (const from of ['^1', 'file:old']) {
          await check((fn, effects) => {
            let n = 0
            const lock = new Proxy({ version: '1.0.0', from, resolved: './new' }, {
              get (data, key) {
                effects.push(key)
                if (key === change && ++n === nth) {
                  if (replacement === 'error') {
                    throw new TypeError('bad lock metadata')
                  }
                  return replacement
                }
                return data[key]
              },
            })
            return inspect(fn('p', lock, '/tmp'))
          })
        }
      }
    }
  }
  for (const code of ['EACCES', 'EIO', 'EAPIPROCESS']) {
    const { js, candidate } = await contrast(fn => fn('x', {
      version: '1.0.0', get from () { throw Object.assign(new Error('failed'), { code }) },
    }))
    assert.equal(js.state.error, undefined)
    assert.equal(candidate.state.error.properties[1][0][3][1], code)
  }
  for (const invalid of [1, {}, [], true, 'version']) {
    const result = await protect(() => call('arb.lockSpec', invalid))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-lock-spec', 'spec-from-lock', native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
