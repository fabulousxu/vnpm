'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { mkdirSync, writeFileSync } = require('node:fs')
const { resolve, join } = require('node:path')
const { runCases, shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const tag = 'exec/lib/run-script.js'
const old = createRequire(resolve(process.argv[2], 'node_modules/libnpmexec/lib/run-script.js'))
const local = createRequire(require.resolve('../../workspaces/libnpmexec/lib/run-script.js'))
const replace = (id, exports) => {
  require.cache[id] = { id, loaded: true, exports }
}

let observed
let tty
const ci = { isCI: false }
const noTTY = () => {
  observed.push('tty')
  return !tty
}
let original
const run = async ({ chalk, ...opts }) => {
  observed.push(['execute', opts.args === original, !!chalk, shape(opts)])
  if (opts.fail) {
    throw Object.assign(new Error('failed child'), { code: 17 })
  }
  return { signal: null, code: 0 }
}

for (const loader of [old, local]) {
  replace(loader.resolve('./no-tty.js'), noTTY)
  replace(loader.resolve(loader === old ? '@npmcli/run-script' : '../../run-script.cjs'), run)
  replace(loader.resolve(loader === old ? 'ci-info' : '../../exec-ci.cjs'), ci)
}
const candidate = local('./run-script.js')
const style = key => value => {
  observed.push([key, value])
  return '<' + key + '>' + value + '</' + key + '>'
}

const trial = ({ args = [], command = '', path = 'missing', shell, prompt = false, server = false,
  locationMsg, fail = false, badChalk = false }) => async (fn, base, effects) => {
  observed = effects
  ci.isCI = server
  tty = prompt
  const chalk = { reset: style('r'), bold: style('b'), dim: style('d') }
  const flatOptions = { argv: [1], stdio: 'pipe', args: ['other'], event: 'test',
    path: 'override', scriptShell: 'wrong', binPaths: ['wrong'], pkg: { bad: true },
    chalk: badChalk ? null : chalk, fail }
  const params = { args: [...args], call: command, flatOptions, path: resolve(path), binPaths: ['a', 'b'],
    runPath: resolve('project'), scriptShell: shell, locationMsg }
  original = params.args
  const out = (...args) => observed.push(['output', ...args])
  process.on('output', out)
  try {
    const task = fn(params)
    effects.push(['immediate', [...original]])
    return await task
  } finally {
    process.off('output', out)
    effects.push(['settled', [...params.args], params.args === original])
  }
}

const tests = async (compare, protect) => {
  const programs = ['a b', 'echo', '', 'a|&()^,;*<?=.@>', 'a\rb', 'a\nb', 'evil";run',
    'if', '%path%', '!done!', "'‘’‚‛", "O'Brien", 'a\\b', 'A=1', 'x\\', 'Ω🤖', '$(echo mistake)',
    'quote`a`) $b', 'bin\\"c', 'a\x00b', '\t', '\x1f', '^@=', '路径\'a', '\u2028', '$*']
  const shells = [undefined, '', 'sh', 'bin/bash', 'cMd', 'C:\\bin\\CMD.exe', '/x/cmd',
    '/command', 'cmd1', 'pwsh', 'pOWErShELL.Exe', 'c:\\PowerShell', '/x/pwsh.exe', 'mypwsh']
  for (const shell of shells) {
    for (const exe of programs) {
      const args = [exe, "O'Brien", '', 'x -y', '$(date)', '‘’‚‛']
      const r = await compare(tag, trial({ args, shell }))
      const invalid = /(?:^|[\\/])cmd(?:\.exe)?$/i.test(shell) && /["%!\x00-\x1f]/.test(exe)
      if (invalid) {
        assert.equal(r.state.error.properties[1][0][3][1], 'EINVALIDCOMMAND')
        assert.equal(r.effects.length, 2)
      } else {
        assert.equal(r.state.error, undefined)
        assert.equal(r.effects[1][0], 'execute')
      }
    }
    for (const command of ['a && b', shell || 'ls']) {
      for (const args of [[], ['abc', "a'b"]]) {
        await compare(tag, trial({ shell, command, args }))
      }
    }
    for (const server of [false, true]) {
      for (const prompt of [false, true]) {
        for (const locationMsg of [undefined, 'workspace']) {
          const r = await compare(tag, trial({ shell, prompt, server, locationMsg }))
          const count = event => r.effects.filter(e => e[0] === event).length
          assert.equal(count('execute'), Number(!(server && prompt)))
          assert.equal(count('output'), Number(!server && prompt))
          assert.equal(r.logs.length, Number(server && prompt))
        }
      }
    }
  }
  await compare(tag, trial({ shell: 'sh', prompt: true, badChalk: true }))
  await compare(tag, trial({ shell: 'sh', fail: true, args: ['exit', '1'] }))
  const docs = [null, '{', 'null', '1', '[]', '{}', '{"name":"foo"}',
    '{"name":"@s/p","version":"1.2.3","bin":"./b","scripts":{"test":"t","npx":"wrong"}}',
    '{"name":"p","bin":["./bin/a","bin/other"],"version":"1.0.0","scripts":{}}',
    '{"name":"p","scripts":{"bad":false,"valid":"v","num":7},"config":{"y":2}}',
    '{"name":"p","version":"2.1.3","directories":{"bin":"bin"}}',
    '{"name":"p","bundleDependencies":true,"dependencies":{"t":"1"}}',
    '{"name":"p","_id":"spoof","_from":"old","_resolved":"file:hi"}',
    '{"name":"p","man":"doc.m","funding":"url","engines":{"node":">=22"}}',
    '{"name":"p","workspaces":["a"],"scripts":null,"devDependencies":{}}']
  for (const [id, doc] of docs.entries()) {
    const path = resolve('pkg' + id)
    mkdirSync(join(path, 'bin', 'inner'), { recursive: true })
    writeFileSync(join(path, 'bin', 'inner', 'b'), 'echo b')
    writeFileSync(join(path, 'bin', 'c'), 'echo c')
    if (doc !== null) {
      writeFileSync(join(path, 'package.json'), doc)
    }
    for (const args of [[], ['program', 'ok']]) {
      await compare(tag, trial({ args, path, shell: 'sh' }))
    }
  }

  for (const [op, input] of [['plan', null], ['plan', [3, '', '', []]], ['plan', ['', '', '', [3]]],
    ['ci', true], ['ci', [[null], true, '']], ['ciKeys', 2], ['prompt', [true]], ['manifest', 'relative'],
    ['manifest', false], ['manifest', '/bad\x00']]) {
    const r = await protect(tag, () => call('exec.' + op, input))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('exec-run.jsonl', { [tag]: candidate }, tests)
