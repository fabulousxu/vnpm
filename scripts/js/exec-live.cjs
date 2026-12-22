'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve, join } = require('node:path')
const { mkdirSync, writeFileSync, existsSync, readFileSync, unlinkSync, readdirSync } = require('node:fs')
const { runCases } = require('./api-live.cjs')
const { callSync } = require('../../workspaces/bridge.cjs')
const tag = 'exec/lib/run-script.js'
const api = require('../../workspaces/libnpmexec/lib/run-script.js')
const dir = resolve('project', 'run here')
const root = resolve('project', 'manifest')
const dest = resolve(dir, 'ledger')
const first = resolve('commands')
const second = resolve('other')
const bin = resolve(dir, 'node_modules/.bin')
const lookup = createRequire(resolve(process.argv[2], 'node_modules/libnpmexec/package.json'))
const rawId = lookup.resolve('ci-info')
const mappedId = require.resolve('../../workspaces/exec-ci.cjs')
const strings = ['one', '', 'two words', "a'b", '$HOME', '$(touch trap)', '‘x’', '\n', 'a|b', '*']
const fields = ['npm_lifecycle_event', 'npm_lifecycle_script', 'npm_package_name', 'npm_package_version',
  'npm_package_config_marker', 'npm_package_json', 'npm_package_bin_probe', 'EXTRA']
const body = where => '#!/bin/sh\nprintf "%s\\000" ' +
  ['"' + where + '"', '"$PWD"', ...fields.map(k => '"$' + k + '"'), '"$#"', '"$@"'].join(' ') +
  ' > ledger\nexit "$EXIT_CODE"\n'
const labels = ['probe', "can\'t", 'evil; touch trap', 'x$(touch trap)', 'x`touch trap`',
  'a & b', 'HOME=data', 'x | cat', 'x"b', 'probe test', 't\nx', 'x\\z', '‘x’']
const manifest = { name: 'exec-fixture', version: '1.2.3', config: { marker: 'one' },
  bin: { probe: './probe.js' }, scripts: { npx: 'touch trap', preinstall: 'touch trap' } }

const manager = createRequire(lookup.resolve('@npmcli/run-script'))('./signal-manager.js')
const execute = ({ name = 'probe', args = strings, shell = 'sh', bins = [first, second],
  status = 0, command = '', path = root, runPath = dir, opts = {}, spawnFailure = false }) =>
  async (fn, base, effects) => {
    const input = (...args) => effects.push(['input', ...args])
    const argv = command ? [...args] : [name, ...args]
    const options = {
      flatOptions: { env: { EXTRA: 'value', EXIT_CODE: String(status) }, ...opts },
      args: argv, call: command, path, runPath, scriptShell: shell, binPaths: bins,
    }
    const signals = ['SIGINT', 'SIGTERM'].map(sig => [sig, process.listenerCount(sig), process.listeners(sig).includes(manager.handleSignal)])
    process.on('input', input)
    try {
      return await fn(options)
    } finally {
      process.off('input', input)
      effects.push(['argv', argv])
      for (const [sig, count, present] of signals) {
        if (spawnFailure && fn !== api) {
          assert.equal(process.listenerCount(sig), present ? count : count + 1)
          assert(process.listeners(sig).includes(manager.handleSignal))
        } else {
          assert.equal(process.listenerCount(sig), count)
        }
        if (spawnFailure) {
          effects.push(['signal', sig, count, process.listenerCount(sig)])
        }
      }
      if (existsSync(dest)) {
        const data = readFileSync(dest)
        effects.push(['receipt', data.toString('hex')])
        unlinkSync(dest)
      }
      assert.deepEqual(readdirSync(dir), ['node_modules'])
      assert.equal(existsSync(join(root, 'trap')), false)
      assert.equal(existsSync('trap'), false)
    }
  }

const tests = async (compare, protect, origin, contrast) => {
  for (const where of [first, second, bin, root]) {
    mkdirSync(where, { recursive: true })
  }
  writeFileSync(join(root, 'package.json'), JSON.stringify(manifest))
  for (const name of labels) {
    for (const [prefix, location] of [[first, 'first'], [second, 'second'], [bin, 'local']]) {
      writeFileSync(join(prefix, name), body(location), { mode: 0o755 })
    }
  }
  for (const name of labels) {
    for (const [bins, location] of [[[first, second], 'first'], [[second], 'second'], [[], 'local']]) {
      for (const status of [0, 17]) {
        const r = await compare(tag, execute({ name, bins, status }))
        assert.equal(!!r.state.error, status !== 0)
        assert.deepEqual(r.effects.slice(0, 3), [['input', 'start'], ['input', 'end'], ['argv', strings]])
        const ledger = Buffer.from(r.effects[3][1], 'hex').toString().split('\x00')
        assert.deepEqual(ledger.slice(0, 3), [location, dir, 'npx'])
        assert.deepEqual(ledger.slice(4), ['exec-fixture', '1.2.3', 'one', join(dir, 'package.json'),
          'probe.js', 'value', String(strings.length), ...strings, ''])
      }
    }
  }
  for (const path of [root, dir, 'project/manifest', 'absent']) {
    for (const shell of ['sh', '/bin/bash', undefined]) {
      for (const command of ['probe', 'true && probe', '']) {
        await compare(tag, execute({ path, shell, command }))
      }
    }
  }
  for (const opts of [{ cmd: 'probe' }, { nodeGyp: 'selected' }, { env: false },
    { cmd: 3 }, { stdioString: true }, { args: [true], event: 'ignored', stdio: 'pipe' }]) {
    await compare(tag, execute({ opts }))
  }
  for (const data of [{ shell: 3 }, { shell: null }, { shell: ['cmd.exe'] }, { shell: {} },
    { shell: false }, { runPath: '' },
    { bins: [first + ':part', second] }]) {
    await compare(tag, execute(data))
  }

  {
    const { original, native } = await contrast(tag, execute({ runPath: join(root, 'package.json') }), [])
    assert.equal(original.state.error.properties[1].find(f => f[0] === 'code')[3][1], 'ENOTDIR')
    assert.deepEqual(original.effects, [['input', 'start'], ['argv', strings]])
    assert.deepStrictEqual(native, { ...original, effects: [['input', 'start'], ['input', 'end'], ['argv', strings]] })
  }
  for (const [index, data] of [{ shell: '/absent/fixture' }, { runPath: 'missing' }].entries()) {
    const { original, native } = await contrast(tag, execute({ ...data, spawnFailure: true }), [])
    const signals = ['SIGINT', 'SIGTERM']
    const start = [['input', 'start'], ['input', 'end'], ['argv', strings]]
    assert.deepEqual(original.effects, [...start, ...signals.map(sig => ['signal', sig, index, 1])])
    assert.deepEqual(native.effects, [...start, ...signals.map(sig => ['signal', sig, 1, 1])])
    assert.equal(original.state.error.properties[1].find(f => f[0] === 'code')[3][1], 'ENOENT')
    assert.deepStrictEqual(native, { ...original, effects: native.effects })
  }

  const saved = process.env
  const markers = callSync('exec.ciKeys', null)
  assert(markers.length > 40)
  try {
    for (const env of [{}, { CI: 'false' }, { CI: 'False' }, { CI: '0' }, { NODE: 'nothing' },
      { NODE: '/app/.heroku/node/bin/node' }, { CI: 'false', NODE: '/app/.heroku/node/bin/node' },
      ...markers.flatMap(key => [{ [key]: '1' }, { [key]: '' }, { [key]: '1', CI: 'false' }])]) {
      const result = await protect(tag, () => {
        process.env = { ...env }
        delete require.cache[rawId]
        delete require.cache[mappedId]
        return [require(rawId).isCI, require(mappedId).isCI]
      })
      const pair = result.state.result[1]
      assert.deepStrictEqual(pair[0][3], pair[1][3])
    }
  } finally {
    process.env = saved
  }
}

runCases('exec-live.jsonl', { [tag]: api }, tests)
