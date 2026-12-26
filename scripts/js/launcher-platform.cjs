'use strict'

// Exercise the packaged JS files without rewriting them. Use Node's real
// path libraries but record all calls into the simulated operating system.
const assert = require('node:assert/strict')
const { EventEmitter } = require('node:events')
const { readFileSync } = require('node:fs')
const { constants } = require('node:os')
const { resolve, posix, win32 } = require('node:path')
const { compileFunction } = require('node:vm')
const scripts = new Map()
for (const file of ['bin/npm-cli.js', 'bin/npx-cli.js', 'bin/npm-prefix.js', 'bin/npm-shim.js',
  'bin/launcher.cjs', 'lib/cli/exit-handler.js', 'lib/cli/validate-engines.js']) {
  const filename = resolve(process.argv[2], file)
  const source = readFileSync(filename, 'utf8')
  scripts.set(file, compileFunction(source, ['module', 'require', '__dirname', 'process', 'console'], { filename }))
}

const fixture = (platform, layout, args) => {
  const windows = platform === 'win32'
  const { join, dirname } = windows ? win32 : posix
  const root = windows ? 'C:\\Program Files\\安装\\vnpm' : '/tmp/安装 目录/vnpm'
  const node = windows ? 'C:\\Node\\node.exe' : '/bin/node'
  const suffix = windows ? '.exe' : ''
  const path = name => join(root, 'bin', name + suffix)
  const build = name => join(root, '.lake/build/bin', name + suffix)
  const available = new Set()
  for (const name of ['vnpm', 'vnpx', 'vnpm-prefix']) {
    if (layout === 'installed' || layout === 'both') {
      available.add(path(name))
    }
    if (layout === 'source' || layout === 'both' || layout === 'unmarked') {
      available.add(build(name))
    }
    if (layout === 'source' || layout === 'both' || layout === 'empty') {
      available.add(join(root, 'lakefile.toml'))
    }
    // A binary for the other platform cannot fill a missing entry.
    available.add(join(root, 'bin', name + (windows ? '' : '.exe')))
  }
  const file = layout === 'source' ? build : path
  const actions = []
  const responses = []
  const signals = []
  const errors = []
  const child = Object.assign(new EventEmitter(), {
    exitCode: null, signalCode: null,
    kill: signal => signals.push(['child', signal]),
  })
  const env = { LANG: 'C', PATH: 'not-used' }
  const host = Object.assign(new EventEmitter(), {
    platform, env, pid: 43, version: process.version,
    kill: (pid, signal) => signals.push([pid, signal]),
    execve: (...args) => actions.push(['execve', ...args]),
  })
  const execute = (type, args) => {
    actions.push([type, ...args])
    assert(responses.length, 'unexpected launch')
    const result = responses.shift()
    if (result instanceof Error) {
      throw result
    }
    return result
  }
  const modules = new Map([
    ['../../package.json', JSON.parse(readFileSync(resolve(process.argv[2], 'package.json')))],
    ['node:fs', { existsSync: path => available.has(path) }],
    ['node:path', { join }], ['node:os', { constants }],
    ['node:child_process', {
      spawn: (...args) => execute('spawn', args),
      spawnSync: (...args) => execute('sync', args),
    }],
  ])
  const load = key => {
    if (!modules.has(key)) {
      const file = new Map([
        ['./launcher.cjs', 'bin/launcher.cjs'],
        ['../lib/cli/exit-handler.js', 'lib/cli/exit-handler.js'],
        ['../lib/cli/validate-engines.js', 'lib/cli/validate-engines.js'],
      ]).get(key) || key
      assert(scripts.has(file), 'unexpected import ' + file)
      const module = { exports: {} }
      scripts.get(file)(module, load, dirname(join(root, file)), host, { error: message => errors.push(message) })
      modules.set(key, module.exports)
    }
    return modules.get(key)
  }
  const run = name => {
    const entry = 'bin/' + name + '.js'
    host.argv = [node, join(root, entry), ...args]
    load(entry)
    assert.equal(responses.length, 0)
  }
  return { host, child, file, suffix, actions, responses, signals, errors, run, env }
}

const args = ['', 'one two', 'a"b', '$HOME', 'x\ny', '中文', 'a\\b', '--', '*', '%X%']
const inherited = { stdio: 'inherit' }
const listening = ['SIGINT', 'SIGTERM', 'SIGHUP', 'SIGQUIT']
const reason = new Error('fixture failed')
let supervised = 0
let synchronous = 0
let missing = 0
let failed = 0

for (const platform of ['linux', 'win32']) {
  const windows = platform === 'win32'
  for (const layout of ['installed', 'source', 'both']) {
    for (const name of ['npm', 'npx']) {
      for (const finish of [0, 23, 127, null, 'SIGTERM', 'error', 'throw']) {
        const f = fixture(platform, layout, args)
        f.responses.push(finish === 'throw' ? reason : f.child)
        f.run(name + '-cli')
        assert.equal(f.host.listenerCount('uncaughtException'), 0)
        assert.equal(f.host.listenerCount('unhandledRejection'), 0)
        assert.deepEqual(f.actions, [['spawn', f.file('v' + name), args, inherited]])
        if (finish !== 'throw') {
          assert.equal(f.host.exitCode, undefined)
          for (const signal of listening) {
            assert.equal(f.host.listenerCount(signal), Number(!windows))
            f.host.emit(signal, signal)
          }
          assert.deepEqual(f.signals, windows ? [] : listening.map(signal => ['child', signal]))
          f.signals.length = 0
          f.child.exitCode = 0
          f.host.emit('SIGINT', 'SIGINT')
          f.child.exitCode = null
          f.child.signalCode = 'SIGINT'
          f.host.emit('SIGINT', 'SIGINT')
          assert.deepEqual(f.signals, [])
          if (finish === 'error') {
            f.child.emit('error', reason)
          }
          const signal = finish === 'SIGTERM' ? finish : null
          f.child.emit('close', typeof finish === 'number' ? finish : null, signal)
          assert.deepEqual(f.signals, signal ? [[43, signal]] : [])
        }
        assert.deepEqual(f.host.eventNames(), [])
        assert.deepEqual(f.errors, ['error', 'throw'].includes(finish) ? ['vnpm: fixture failed'] : [])
        assert.equal(f.host.exitCode, finish === 'SIGTERM' ? 128 + constants.signals.SIGTERM
          : typeof finish === 'number' ? finish : 1)
        supervised++
      }
    }
    for (const available of [false, true]) {
      for (const name of [null, 'npm', 'npx', '', 'unknown']) {
        const f = fixture(platform, layout, name === null ? args : [name, ...args])
        if (!available) {
          delete f.host.execve
        }
        const expected = []
        const prefix = f.file('vnpm-prefix')
        let target = prefix
        if (name !== null) {
          target = f.file(name === 'npx' ? 'vnpx' : 'vnpm')
          f.responses.push({ status: 0, stdout: JSON.stringify(target) + '\n' })
          expected.push(['sync', prefix, ['--select', name || 'npm'],
            { encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] }])
        }
        const argv = name === null ? [] : args
        if (windows || !available) {
          f.responses.push({ status: 57 })
          expected.push(['sync', target, argv, inherited])
        } else {
          expected.push(['execve', target, [target, ...argv], f.env])
        }
        f.run(name === null ? 'npm-prefix' : 'npm-shim')
        assert.deepEqual(f.actions, expected)
        assert.deepEqual(f.errors, [])
        assert.equal(f.host.exitCode, windows || !available ? 57 : undefined)
        synchronous++
      }
    }
  }
  for (const [response, text] of [
    [reason, 'fixture failed'],
    [{ error: reason }, 'fixture failed'],
    [{ status: 2, stdout: '"unused"' }, 'Could not determine Node.js install directory'],
    [{ status: null, signal: 'SIGINT' }, 'Could not determine Node.js install directory'],
    [{ status: 0, stdout: '' }, 'Unexpected end of JSON input'],
  ]) {
    const f = fixture(platform, 'installed', ['npx', ...args])
    f.responses.push(response)
    f.run('npm-shim')
    assert.deepEqual(f.actions, [['sync', f.file('vnpm-prefix'), ['--select', 'npx'],
      { encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] }]])
    assert.deepEqual(f.errors, [text])
    assert.equal(f.host.exitCode, 1)
    failed++
  }
  for (const response of [{ error: reason }, { signal: 'SIGTERM', status: null }, { status: null }]) {
    const f = fixture(platform, 'source', args)
    delete f.host.execve
    f.responses.push(response)
    f.run('npm-prefix')
    assert.deepEqual(f.actions, [['sync', f.file('vnpm-prefix'), [], inherited]])
    assert.equal(f.host.exitCode, 1)
    assert.deepEqual(f.errors, response.error ? ['vnpm: fixture failed'] : [])
    assert.deepEqual(f.signals, response.signal ? [[43, 'SIGTERM']] : [])
    failed++
  }
  for (const layout of ['unmarked', 'empty', 'absent']) {
    for (const [entry, native] of [['npm-cli', 'vnpm'], ['npx-cli', 'vnpx'],
      ['npm-prefix', 'vnpm-prefix'], ['npm-shim', 'vnpm-prefix']]) {
      const f = fixture(platform, layout, args)
      f.run(entry)
      assert.deepEqual(f.actions, [])
      assert.deepEqual(f.signals, [])
      assert.equal(f.host.exitCode, 1)
      const prefix = entry === 'npm-shim' ? '' : 'vnpm: '
      assert.deepEqual(f.errors, [prefix + 'missing ' + native + f.suffix +
        ' in this installation. Run lake build in the vnpm source tree.'])
      missing++
    }
  }
}
process.stdout.write(JSON.stringify({ supervised, synchronous, missing, failed }))
