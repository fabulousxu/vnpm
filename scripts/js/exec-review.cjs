'use strict'

const assert = require('node:assert/strict')
const { join, resolve } = require('node:path')
const { existsSync, mkdirSync, writeFileSync } = require('node:fs')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')

const tag = 'exec/lib/strict-allow-scripts-preflight.js'
const candidate = require('../../workspaces/libnpmexec/lib/strict-allow-scripts-preflight.js')
const source = 'https://example.test/p/-/p-1.2.3.tgz'
const sha = 'a'.repeat(40)
const git = 'git+https://example.test/g/p.git'
const label = 'declared@9.9.9'
const command = 'echo SHOULD-NOT-RUN > ' + resolve('marker')
const pkg = { name: 'declared', version: '9.9.9', scripts: { install: command } }
const strict = { strictAllowScripts: true }
const node = options => ({ name: 'alias', package: pkg, resolved: source, ...options })
const edge = (name, spec = '*') => new Set([{ name, spec }])
const link = (name, registry = true) => ({ isRegistryDependency: registry, edgesIn: edge(name) })
const test = (nodes, opts = {}, mode = 'ready') => async (fn, base, effects) => {
  const tree = { inventory: new Map(nodes.map((n, i) => [String(i), n])) }
  const options = { ...strict, ...opts }
  const arb = {
    idealTree: mode === 'ready' ? tree : null,
    async buildIdealTree (o) {
      assert.equal(o, options)
      effects.push('start')
      await Promise.resolve()
      if (mode === 'fail') {
        throw Object.assign(new Error('cannot build'), { code: 'EFIXTURE' })
      }
      if (mode === 'mutate') {
        o.allowScripts.p = true
      }
      this.idealTree = mode === 'absent' ? undefined : mode === 'invalid' ? {} : tree
      effects.push('built')
    },
  }
  const before = JSON.stringify(nodes)
  try {
    return await fn(arb, options)
  } finally {
    assert.equal(JSON.stringify(nodes), before)
    assert.equal(existsSync('marker'), false)
  }
}
const error = (r, code = 'ESTRICTALLOWSCRIPTS') =>
  assert.equal(r.state.error?.properties[1][0][3][1], code)
const ok = r => assert.deepStrictEqual(r.state.result, ['undefined', undefined])

const tests = async (compare, protect, origin, contrast) => {
  for (const strictAllowScripts of [false, true, undefined]) {
    for (const ignoreScripts of [false, true]) {
      for (const dangerouslyAllowAllScripts of [false, true]) {
        const opts = { strictAllowScripts, ignoreScripts, dangerouslyAllowAllScripts }
        const active = strictAllowScripts && !ignoreScripts && !dangerouslyAllowAllScripts
        for (const mode of ['ready', 'build', 'fail']) {
          const r = await compare(tag, test([node()], opts, mode))
          assert.deepStrictEqual(r.effects, active && mode !== 'ready'
            ? mode === 'fail' ? ['start'] : ['start', 'built'] : [])
          if (active) {
            error(r, mode === 'fail' ? 'EFIXTURE' : undefined)
          } else {
            ok(r)
          }
        }
      }
    }
  }

  ok(await compare(tag, test([])))
  for (const k of ['isProjectRoot', 'isWorkspace', 'isLink', 'inBundle', 'inert']) {
    ok(await compare(tag, test([node({ [k]: true })])))
  }
  for (const parent of [null, {}]) {
    for (const extraneous of [false, true]) {
      for (const linksIn of [undefined, new Set(), new Set([link('p')])]) {
        for (const prune of [true, false]) {
          const r = await compare(tag, test([node({ parent, extraneous, linksIn })], { prune }))
          if (extraneous && !parent && linksIn?.size === 0) {
            ok(r)
          } else {
            error(r)
          }
        }
      }
    }
  }
  const more = { scripts: { prepare: 'build', postinstall: 'third', install: 'second',
    preinstall: 'first', prepack: 'irrelevant' } }
  const mixed = [node({ package: more, resolved: 'file:pkg' }), node({ isWorkspace: true }), node()]
  const denied = await compare(tag, test(mixed))
  error(denied)
  assert(denied.state.error.message.includes('2 package(s)'))
  assert(denied.state.error.message.includes('  alias (preinstall: first; install: second; ' +
    'postinstall: third; prepare: build)\n  ' + label + ' (install: ' + command + ')'))

  const options = [null, { declared: true }, { alias: false }, { p: true }, { p: false },
    { p: 'yes' }, { 'p@1.2.3': true }, { 'p@9.9.9': true }, { 'p@^1': true }, { 'p@1.2.3': false },
    { 'p@1.2.3 || 2.0.0': true }, { [source]: true }, { [git]: true }, { [git + '#aaaaaaa']: true },
    { 'file:./pkg': true }, { 'file:../pkg': false }, { 'https://example.test/pkg.tgz': true },
    { 'bad name': true }, Object.create({ p: true })]
  const store = { path: resolve('node_modules/.store/p'), root: { path: process.cwd() },
    resolved: null, isRegistryDependency: false, edgesIn: new Set() }
  const same = new Set([link('p'), link('p')])
  const inputs = [{}, { isRegistryDependency: false }, { resolved: 'file:pkg' },
    { resolved: 'https://example.test/pkg.tgz' }, { resolved: git + '#' + sha },
    { resolved: null }, { resolved: null, version: '1', edgesIn: edge('p') },
    { resolved: null, version: '2', edgesIn: edge('alias', 'npm:p@^1') },
    { resolved: null, version: '3', edgesIn: edge('alias', 'file:pkg') },
    { resolved: null, realpath: resolve('pkg'), linksIn: new Set([{ resolved: 'file:../pkg' }]) },
    { ...store, linksIn: same }, { ...store, edgesIn: undefined, linksIn: same },
    { ...store, linksIn: new Set([link('p'), link('q')]) },
    { ...store, linksIn: new Set([link('p'), link('p', false)]) }]
  for (const input of inputs) {
    for (const allowScripts of options) {
      const result = await compare(tag, test([node(input)], { allowScripts }))
      if (Object.keys(input).length === 0) {
        if (allowScripts?.declared || allowScripts?.['p@9.9.9']) {
          error(result)
        } else if (allowScripts && Object.hasOwn(allowScripts, 'p') && typeof allowScripts.p === 'boolean') {
          ok(result)
        }
      }
    }
  }
  for (const resolved of [source, undefined, '', 'file:pkg', git, 'https://example.test/pkg.tgz',
    'http://a/b/-/x-y-1', 'https://a/-/x-1', 'https://a//-/x-1', 'https://a///-/x-1',
    'https://a/b/-/-1', 'http://a/x/y/-/x-1/blah', 'HTTP://a/x/-/x-1', 'https://a/x/-/-/q-2']) {
    for (const isRegistryDependency of [undefined, false, true]) {
      const local = node({ resolved, isRegistryDependency, package: { scripts: { prepare: 'P' } } })
      await compare(tag, test([local]))
      await compare(tag, test([{ ...local, package: more }]))
    }
  }
  let dir = 0
  for (const gyp of [false, true]) {
    for (const file of [null, '{bad', '{}', JSON.stringify(pkg),
      JSON.stringify({ version: '9.9.9', scripts: { prepare: 'disk prep' } }),
      JSON.stringify({ version: '1.2.3', scripts: { postinstall: 'disk post' } })]) {
      const path = resolve('disk', String(gyp), String(++dir))
      mkdirSync(path, { recursive: true })
      if (file) {
        writeFileSync(join(path, 'package.json'), file)
      }
      if (gyp) {
        writeFileSync(join(path, 'binding.gyp'), '{}')
      }
      for (const hasInstallScript of [true, false]) {
        for (const isRegistryDependency of [true, false]) {
          for (const manifest of [{}, { version: '9.9.9' }, { gypfile: false }, pkg, more]) {
            await compare(tag, test([node({ path, package: manifest, hasInstallScript, isRegistryDependency })]))
          }
        }
      }
    }
  }

  for (const field of ['ignoreScripts', 'dangerouslyAllowAllScripts']) {
    for (const value of [1, 'false', [], {}]) {
      const pair = await contrast(tag, test([node()], { [field]: value }), [])
      ok(pair.original)
      error(pair.native)
    }
  }
  for (const mode of ['invalid', 'absent']) {
    const pair = await contrast(tag, test([node()], {}, mode), [])
    ok(pair.original)
    error(pair.native, 'EINVALIDTREE')
  }
  const changed = await contrast(tag, (...args) => test([node()], { allowScripts: {} }, 'mutate')(...args), [])
  ok(changed.original)
  error(changed.native)
  for (const key of ['exec.required', 'exec.review']) {
    for (const input of [null, [true, false], ['', {}, []], ['/', {}, [null]]]) {
      const r = await protect(tag, () => call(key, input))
      error(r, 'EAPIPROTOCOL')
    }
  }
}

runCases('exec-review.jsonl', { [tag]: candidate }, tests)
