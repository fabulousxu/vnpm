'use strict'

const t = require('tap')
const fs = require('node:fs')
const { join } = require('node:path')
const child = require('../vnpm-adapter/workspaces/child.cjs')
const run = require('../vnpm-adapter/workspaces/run-script.cjs')
const env = require('../vnpm-adapter/workspaces/hook-env.cjs')

t.test('provider integrity and selected fields', async t => {
  const tmp = t.testdir({ file: 'x' })
  t.throws(() => child.verify(tmp), /digest/)
  t.throws(() => child.verify(join(tmp, 'file')), /directory/)
  fs.symlinkSync('file', join(tmp, 'link'))
  t.throws(() => child.verify(tmp), /entry/)
  const sparse = [undefined, false, 0, null]
  sparse.extra = 1
  const mapped = await env('/root', tmp, 'version', 'echo', { config: sparse }, { PATH: '/dir', A: 'x' })
  t.equal(mapped.npm_package_config_1, '')
  t.equal(mapped.npm_package_config_2, '0')
  t.equal(mapped.npm_package_config_extra, undefined)
  t.equal(mapped.A, 'x')
})

t.test('foreground status and validation', async t => {
  const path = t.testdir()
  const options = { path, pkg: {}, event: 'version', env: {} }
  await t.rejects(run({ ...options, path: '' }), TypeError)
  await t.rejects(run({ ...options, path: 42 }), TypeError)
  await t.rejects(run({ ...options, scriptShell: false }), TypeError)
  t.same(await run(options), { code: 0, signal: null })
  const start = (version, extra) => run({ ...options, pkg: { scripts: { version } }, ...extra })
  const listeners = process.listenerCount('SIGINT')
  await t.rejects(start('exit 13'), { code: 13, event: 'version' })
  await t.rejects(start('exit 0', { scriptShell: join(path, 'missing') }), { code: 'ENOENT' })
  t.equal(process.listenerCount('SIGINT'), listeners)
  const a = start('echo A > a', { scriptShell: '/bin/sh' })
  const b = start('echo B > b')
  t.same((await Promise.all([a, b])).map(r => r.code), [0, 0])
  t.equal(process.listenerCount('SIGINT'), listeners)
})

t.test('directed signal, concurrent listeners and cleanup', async t => {
  const path = t.testdir()
  const event = 'preversion'
  const pending = name => run({ path, event, pkg: { _id: 'p@1',
    scripts: { [event]: `echo ready > ${name}; i=0; while [ $i -lt 700 ]; do sleep 0.02; i=$((i+1)); done` } } })
  const sig = []
  const catchTerm = signal => sig.push(signal)
  process.on('SIGTERM', catchTerm)
  const listeners = process.listenerCount('SIGTERM')
  const pair = Promise.allSettled([pending('one'), pending('two')])
  const deadline = Date.now() + 10000
  while (!['one', 'two'].every(n => fs.existsSync(join(path, n))) && Date.now() < deadline) {
    await new Promise(resolve => setTimeout(resolve, 5))
  }
  t.ok(fs.existsSync(join(path, 'one')) && fs.existsSync(join(path, 'two')))
  t.equal(process.listenerCount('SIGTERM'), listeners + 1)
  process.emit('SIGTERM', 'SIGTERM')
  const results = await pair
  process.off('SIGTERM', catchTerm)
  t.same(results.map(r => [r.status, r.reason.signal]), [['rejected', 'SIGTERM'], ['rejected', 'SIGTERM']])
  t.ok(sig.length >= 2)
  t.equal(process.listenerCount('SIGTERM'), listeners - 1)
})

t.test('piped execution, argument handling, and inherited search paths', async t => {
  const path = t.testdir()
  const event = 'prepack'
  const pkg = { scripts: { prepack: 'echo test' } }
  const start = opts => run({ path, event, pkg, stdio: 'pipe', ...opts })
  for (const env of [null, 5]) {
    await t.rejects(start({ env }), /invalid env/)
  }
  for (const args of [false, [2]]) {
    await t.rejects(start({ args }), /invalid args/)
  }
  await t.rejects(start({ cmd: 5 }), /invalid cmd/)
  const messages = []
  const inspect = (...args) => messages.push(args)
  process.on('log', inspect)
  try {
    const cmd = 'read -r line || printf "%s\\n" "$npm_config_node_gyp" "$PATH"'
    const result = await start({ cmd, env: { npm_config_node_gyp: 'custom' }, binPaths: ['/first', '/bad:path'] })
    t.match(result.stdout, /^custom\n\/first:\/bad:path:/)
    t.same(messages, [['warn', 'run-script', 'Path contains delimiter (":"), "prepack" script may not behave as expected.']])
    const selected = await start({ nodeGyp: 'selected', cmd: 'printf "%s" "$npm_config_node_gyp"' })
    t.equal(selected.stdout, 'selected')
    const withArgs = await start({ args: ['x y', 'z'], stdioString: false })
    t.same(withArgs.stdout, Buffer.from('test x y z\n'))
    await t.rejects(start({ cmd: 'echo bad >&2; exit 2' }), { code: 2, stderr: 'bad', event })
    await t.rejects(start({ cmd: 'kill -TERM $$' }), { signal: 'SIGTERM', event })
  } finally {
    process.off('log', inspect)
  }
})
