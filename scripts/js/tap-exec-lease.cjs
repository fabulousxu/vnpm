'use strict'

const t = require('tap')
const fs = require('node:fs')
const io = require('node:fs/promises')
const { join } = require('node:path')
const { setTimeout: pause } = require('node:timers/promises')
const lock = require('../vnpm-adapter/workspaces/libnpmexec/lib/with-lock.js')
const validate = require('../vnpm-adapter/workspaces/exec-lease.cjs')
const compromised = { code: 'ECOMPROMISED' }
const mock = (t, onExit, sync = {}, asyncFs = {}) => t.mock(
  '../vnpm-adapter/workspaces/libnpmexec/lib/with-lock.js', {
    'node:fs': { ...fs, ...sync },
    'node:fs/promises': { ...io, ...asyncFs },
    '../vnpm-adapter/workspaces/exec-io.cjs': { onExit },
  })

t.test('one shutdown handler across nested locks with removal on all exits', async t => {
  const path = t.testdir({})
  const a = join(path, 'a')
  const b = join(path, 'b')
  let notify
  let registered = 0
  let removed = 0
  const run = mock(t, fn => {
    notify = fn
    registered++
    return () => removed++
  })
  for (let i = 0; i < 3; i++) {
    await run(a, () => run(b, async () => {
      t.equal(registered, i + 1)
      t.equal(removed, i)
      if (i === 1) {
        notify()
        t.notOk(fs.existsSync(a))
        t.notOk(fs.existsSync(b))
      }
    }))
    t.equal(removed, i + 1)
  }
  const fail = new Error('registration failed')
  await t.rejects(mock(t, () => { throw fail })(a, async () => t.fail()), fail)
  t.notOk(fs.existsSync(a))
  await t.rejects(run(a, () => { throw fail }), fail)
  t.equal(removed, registered)
})

t.test('refuse stale handles and preserve replacement directories', async t => {
  const root = t.testdir({ dir: {}, file: 'data' })
  const key = join(root, 'claim')
  for (const target of ['missing', 'dir']) {
    fs.symlinkSync(target, key)
    await t.rejects(lock(key, t.fail), { code: 'ELOOP' })
    t.equal(fs.readlinkSync(key), target)
    fs.unlinkSync(key)
  }
  await t.rejects(lock(join(root, 'file'), t.fail), { code: 'ENOTDIR' })
  await t.rejects(lock(key, async signal => {
    validate.get(signal)()
    fs.renameSync(key, key + '-old')
    fs.mkdirSync(key)
    t.throws(validate.get(signal), compromised)
  }), compromised)
  t.ok(fs.existsSync(key))
  fs.rmdirSync(key)
  const original = process.cwd()
  try {
    process.chdir(root)
    await lock('claim', async signal => {
      const stamp = fs.statSync(key, { bigint: true }).mtimeNs
      await pause(1350)
      validate.get(signal)()
      t.not(fs.statSync(key, { bigint: true }).mtimeNs, stamp)
    })
  } finally {
    process.chdir(original)
  }
})

t.test('failed claims close descriptors and a renewal races replacement', async t => {
  const root = t.testdir({})
  let closed = 0
  for (const [index, period] of ['claim', 'renew', 'renew-before-stat'].entries()) {
    const path = join(root, 'lock-' + index)
    let entered = false
    const run = mock(t, () => {}, {
      fstatSync: (fd, opts) => {
        const stat = fs.fstatSync(fd, opts)
        if (period === 'claim' || (entered && period === 'renew')) {
          stat.ino++
        }
        return stat
      },
      closeSync: fd => { closed++; fs.closeSync(fd) },
    })
    await t.rejects(run(path, async signal => {
      entered = true
      if (period === 'renew-before-stat') {
        fs.utimesSync(path, 1, 1)
      }
      // The library intentionally unrefs the heartbeat. Keep this test
      // alive until it fires and fail immediately if it never notices.
      await new Promise(resolve => {
        const deadline = setTimeout(resolve, 4000)
        signal.addEventListener('abort', () => {
          clearTimeout(deadline)
          resolve()
        }, { once: true })
      })
      t.ok(signal.aborted)
    }), compromised)
    t.equal(entered, period !== 'claim')
    t.equal(closed, index + 1)
    t.ok(fs.existsSync(path))
  }
})

t.test('shutdown and stale removal preserve failures', async t => {
  const path = t.testdir({})
  let shutdown
  const trouble = Object.assign(new Error('path busy'), { code: 'ENOTEMPTY' })
  const run = mock(t, fn => { shutdown = fn }, { rmdirSync: () => { throw trouble } })
  const warnings = []
  const warn = process.emitWarning
  try {
    process.emitWarning = e => warnings.push(e)
    await run(join(path, 'lock'), async () => shutdown())
  } finally {
    process.emitWarning = warn
  }
  t.same(warnings, [trouble])
  const stale = join(path, 'stale')
  fs.mkdirSync(stale)
  fs.utimesSync(stale, 1, 1)
  await t.rejects(run(stale, t.fail), trouble)
  const fail = mock(t, () => {}, { openSync: null }, { stat: async () => { throw trouble } })
  await t.rejects(fail(join(path, 'partial'), t.fail), compromised)
  await t.rejects(fail(stale, t.fail), trouble)
})

t.test('a path-only renewal cannot reschedule after final release', async t => {
  let started
  const pending = new Promise(resolve => { started = resolve })
  let finish
  const barrier = new Promise(resolve => { finish = resolve })
  let writes = 0
  const run = mock(t, () => {}, { openSync: null }, {
    utimes: async () => {
      writes++
      started()
      await barrier
    },
  })
  const path = join(t.testdir({}), 'claim')
  const timer = setTimeout(() => started(), 5000)
  try {
    await run(path, () => pending)
    t.equal(writes, 1)
    t.notOk(fs.existsSync(path))
  } finally {
    clearTimeout(timer)
    finish()
  }
  await pause(1100)
  t.equal(writes, 1)
})

t.test('backoff includes inspection and cancels its timer on every exit', async t => {
  const bridge = require('../vnpm-adapter/workspaces/bridge.cjs')
  const timers = require('node:timers')
  const root = t.testdir({})
  const failure = new Error('inspection failed')
  for (const mode of ['wait', 'expired', 'busy', 'failure']) {
    const events = []
    let live
    let attempted = false
    const path = join(root, mode)
    fs.mkdirSync(path)
    if (mode !== 'wait') {
      fs.utimesSync(path, 1, 1)
    }
    const run = t.mock('../vnpm-adapter/workspaces/libnpmexec/lib/with-lock.js', {
      'node:timers': {
        ...timers,
        setTimeout: (fn, delay) => {
          t.equal(live, undefined)
          events.push(['arm', delay])
          live = timers.setTimeout(() => {
            events.push('alarm')
            fs.rmdirSync(path)
            fn()
          }, delay)
          return live
        },
        clearTimeout: timer => {
          t.equal(timer, live)
          events.push('clear')
          live = undefined
          timers.clearTimeout(timer)
        },
      },
      'node:fs': {
        ...fs,
        rmdirSync: target => {
          if (mode === 'busy' && !attempted) {
            attempted = true
            throw Object.assign(new Error('busy'), { code: 'EBUSY' })
          }
          return fs.rmdirSync(target)
        },
      },
      '../vnpm-adapter/workspaces/bridge.cjs': {
        ...bridge,
        callSync: (method, args) => {
          if (method === 'exec.lockInspect') {
            events.push(['inspect', args[1]])
            if (mode === 'failure') {
              throw failure
            }
          }
          return bridge.callSync(method, args)
        },
      },
    })
    const attempt = run(path, () => events.push('acquired'))
    if (mode === 'failure') {
      await t.rejects(attempt, failure)
    } else {
      await attempt
    }
    t.equal(live, undefined)
    t.equal(fs.existsSync(path), mode === 'failure')
    t.strictSame(events, [
      ['arm', 100], ['inspect', '100'],
      ...(['wait', 'busy'].includes(mode) ? ['alarm'] : []),
      'clear', ...(mode === 'failure' ? [] : ['acquired']),
    ])
  }
})
