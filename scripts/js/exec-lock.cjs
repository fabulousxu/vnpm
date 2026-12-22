'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { spawn } = require('node:child_process')
const { join, resolve } = require('node:path')
const { once } = require('node:events')
const { setTimeout: pause } = require('node:timers/promises')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const tag = 'exec/lib/with-lock.js'
const api = require('../../workspaces/libnpmexec/lib/with-lock.js')
const reference = require(join(process.argv[2], 'node_modules/libnpmexec/lib/with-lock.js'))
const lock = resolve('cache.lock')
const parked = resolve('parked')
const missing = () => assert(!fs.existsSync(lock))
const stamp = target => fs.lstatSync(target, { bigint: true }).mtimeNs
const old = () => {
  fs.mkdirSync(lock)
  fs.utimesSync(lock, 1, 1)
}
const check = signal => {
  assert.equal(signal.aborted, false)
  assert(signal instanceof AbortSignal)
  assert(fs.statSync(lock).isDirectory())
}
const fail = (r, code) => assert.equal(r.state.error.properties[1].find(([k]) => k === 'code')[3][1], code)

const tests = async (compare, protect, origin, contrast) => {
  const success = async f => {
    const r = await compare(tag, f)
    assert.equal(r.state.error, undefined)
    return r
  }
  for (const stale of [false, true]) {
    for (const value of [undefined, false, 0, -1, '', { x: 1 }, Symbol.for('lock'), 'preserved']) {
      await success(async (fn, base, effects) => {
        if (stale) {
          old()
        }
        const result = await fn(lock, signal => {
          check(signal)
          effects.push('inside')
          return value
        })
        assert.equal(result, value)
        missing()
        return result
      })
    }
    for (const async of [false, true]) {
      const r = await compare(tag, async fn => {
        if (stale) {
          old()
        }
        const error = Object.assign(new Error('failed callback'), { code: 'EFIXTURE' })
        try {
          return await fn(lock, signal => {
            check(signal)
            if (async) {
              return Promise.reject(error)
            }
            throw error
          })
        } finally {
          missing()
        }
      })
      fail(r, 'EFIXTURE')
    }
  }

  fail(await compare(tag, fn => fn(join('absent', 'dir'), () => 0)), 'ENOENT')
  await success((fn, base, effects) => fn(lock, async signal => {
    check(signal)
    const nested = await fn('other.lock', another => {
      check(another)
      assert.notEqual(signal, another)
      effects.push(['inside', fs.existsSync('other.lock')])
      return 7
    })
    effects.push(['after', fs.existsSync('other.lock')])
    return nested
  }))
  for (const stale of [false, true]) {
    await success(async (fn, base, effects) => {
      if (stale) {
        old()
      }
      let contender
      const owner = fn(lock, async signal => {
        check(signal)
        effects.push('hold')
        contender = fn(lock, next => {
          check(next)
          effects.push('next')
          return 3
        })
        await pause(150)
        assert.deepEqual(effects, ['hold'])
        effects.push('release')
        return 2
      })
      const values = [await owner, await contender]
      assert.deepEqual(effects, ['hold', 'release', 'next'])
      missing()
      return values
    })
  }

  await success((fn, base, effects) => fn(lock, async signal => {
    check(signal)
    const initial = stamp(lock)
    for (let i = 0; i < 60 && stamp(lock) === initial; ++i) {
      await pause(100)
    }
    effects.push(stamp(lock) > initial)
    check(signal)
    assert(effects[0])
    return 'renewed'
  }))
  for (const mode of ['delete', 'replace', 'retime']) {
    const pair = await contrast(tag, async (fn, base, effects) => {
      try {
        return await fn(lock, async signal => {
          check(signal)
          if (mode === 'retime') {
            fs.utimesSync(lock, 1, 1)
          } else {
            fs.renameSync(lock, parked)
            if (mode === 'replace') {
              fs.mkdirSync(lock)
            }
          }
          signal.addEventListener('abort', () => effects.push(['abort', signal.aborted]))
          const controller = new AbortController()
          const timeout = setTimeout(() => controller.abort(), 6000)
          try {
            await once(signal, 'abort', { signal: controller.signal })
          } finally {
            clearTimeout(timeout)
          }
        })
      } finally {
        effects.push(fs.existsSync(lock))
        if (fs.existsSync(lock)) {
          if (mode === 'retime') {
            assert.equal(stamp(lock), 1000000000n)
          }
          fs.rmdirSync(lock)
        }
        if (fs.existsSync(parked)) {
          fs.rmdirSync(parked)
        }
      }
    }, [])
    fail(pair.original, 'ECOMPROMISED')
    fail(pair.native, 'ECOMPROMISED')
    assert.deepEqual(pair.original.effects, [['abort', true], false])
    assert.deepEqual(pair.native.effects, [['abort', true], mode !== 'delete'])
    assert.deepStrictEqual(pair.native.state, pair.original.state)
  }

  for (const mode of ['return', 'throw', 'reject']) {
    const { original, native } = await contrast(tag, async (fn, base, effects) => {
      try {
        return await fn(lock, signal => {
          check(signal)
          fs.renameSync(lock, parked)
          fs.mkdirSync(lock)
          if (mode === 'return') {
            return 9
          }
          const error = Object.assign(new Error('callback'), { code: 'EFIXTURE' })
          if (mode === 'throw') {
            throw error
          }
          return Promise.reject(error)
        })
      } finally {
        effects.push(fs.existsSync(lock))
        if (fs.existsSync(lock)) {
          fs.rmdirSync(lock)
        }
        fs.rmdirSync(parked)
      }
    }, [])
    assert.deepEqual(original.effects, [false])
    assert.deepEqual(native.effects, [true])
    if (mode === 'return') {
      assert.deepStrictEqual(original.state.result, ['number', 9])
    } else {
      fail(original, 'EFIXTURE')
    }
    fail(native, 'ECOMPROMISED')
  }

  for (const type of ['missing', 'target', 'file']) {
    const r = await protect(tag, async fn => {
      if (type === 'file') {
        fs.writeFileSync(lock, 'secret')
      } else {
        if (type === 'target') {
          fs.mkdirSync(parked)
        }
        fs.symlinkSync(parked, lock)
      }
      try {
        return await fn(lock, () => assert.fail('untrusted lock'))
      } finally {
        if (type === 'file') {
          assert.equal(fs.readFileSync(lock, 'utf8'), 'secret')
        } else {
          assert.equal(fs.readlinkSync(lock), parked)
        }
        fs.unlinkSync(lock)
        if (type === 'target') {
          fs.rmdirSync(parked)
        }
      }
    })
    fail(r, type === 'file' ? 'ENOTDIR' : 'ELOOP')
  }

  const relocated = await protect(tag, async fn => {
    const cwd = process.cwd()
    fs.mkdirSync('elsewhere')
    const elsewhere = resolve('elsewhere/cache.lock')
    fs.mkdirSync(elsewhere)
    try {
      await fn('cache.lock', signal => {
        check(signal)
        process.chdir('elsewhere')
      })
      missing()
      return fs.statSync(elsewhere).isDirectory()
    } finally {
      process.chdir(cwd)
    }
  })
  assert.equal(relocated.state.result[1], true)

  for (const ns of [-1n, 0n, 1n, 1000000n, 1234567890123456789n]) {
    const prior = ['1', '1234567890123456789', String(ns), true]
    for (const [dev, ino, delta, precise] of [
      ['1', prior[1], 0n, true], ['2', prior[1], 0n, true], ['1', prior[1], 1n, true],
      ['1', prior[1], 0n, false], ['1', '1234567890123456790', 0n, true]]) {
      for (const active of [false, true]) {
        const current = [dev, ino, String(ns + delta), precise]
        const r = await protect(tag, () => call('exec.lockCheck', [active, prior, current]))
        assert.equal(r.state.result[1], active && dev === '1' && ino === prior[1] && delta === 0n && precise)
      }
    }
  }
  for (const delay of [100, 200, 1600, 3200, 5000]) {
    for (const extra of [-1n, 0n, 1n]) {
      const obs = ['1', '2', String(1000000n - extra), true]
      const r = await protect(tag, () => call('exec.lockInspect', ['60001', String(delay), obs]))
      assert.equal(r.state.result[1][0][3][1], extra > 0n)
      assert.equal(r.state.result[1][1][3][1], Math.min(delay * 2, 5000))
    }
  }
  const fake = ['', 'a', '2000000000', false]
  for (const [ns, valid] of [['1999999000', true], ['1500000000', true], ['1499999999', false],
    ['2499999999', true], ['2500000000', false]]) {
    const r = await protect(tag, () => call('exec.lockCheck', [true, fake, ['', 'a', ns, false]]))
    assert.equal(r.state.result[1], valid)
  }
  for (const [op, input] of [['Check', [true, fake, null]], ['Check', [false, null, fake]],
    ['Start', {}], ['Inspect', ['1', '0', fake]], ['Inspect', ['1', '5001', fake]],
    ['Inspect', ['', '100', fake]], ['Inspect', ['1', '', fake]], ['Inspect', ['1', '100', ['', '', '1', true]]]]) {
    fail(await protect(tag, () => call('exec.lock' + op, input)), 'EAPIPROTOCOL')
  }

  for (const mode of ['done', 'exit', 'signal']) {
    const result = await compare(tag, async (fn, base, effects) => {
      const child = spawn(process.execPath, [__filename, process.argv[2], mode, fn === api ? 'api' : 'ref'],
        { stdio: ['pipe', 'pipe', 'pipe'] })
      const finished = once(child, 'exit')
      const stderr = []
      child.stderr.on('data', data => stderr.push(data))
      const entered = String((await once(child.stdout, 'data'))[0])
      assert.equal(entered, 'locked')
      assert(fs.existsSync(lock))
      let acquired = false
      const contender = fn(lock, signal => {
        check(signal)
        acquired = true
        effects.push('next')
        return 4
      })
      await pause(130)
      assert.equal(acquired, false)
      if (mode === 'signal') {
        child.kill('SIGTERM')
      } else {
        child.stdin.end('finish')
      }
      const end = await finished
      assert.equal(Buffer.concat(stderr).length, 0)
      assert.deepStrictEqual(end, mode === 'signal' ? [null, 'SIGTERM'] : [mode === 'exit' ? 13 : 0, null])
      effects.push(end)
      assert.equal(await contender, 4)
      missing()
      return acquired
    })
    assert.equal(result.state.result[1], true)
  }
}

if (process.argv[3]) {
  const enter = process.argv[4] === 'api' ? api : reference
  enter(lock, async signal => {
    check(signal)
    const read = once(process.stdin, 'data')
    process.stdout.write('locked')
    await read
    if (process.argv[3] === 'exit') {
      process.exit(13)
    }
  })
} else {
  runCases('exec-lock.jsonl', { [tag]: api }, tests)
}
