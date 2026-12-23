'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { files, write } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arb-reify-contents.cjs')
const original = old('@npmcli/installed-package-contents')
const json = JSON.stringify

const trial = (id, mask, bundle, cached) => async (api, trace) => {
  const project = resolve('case-' + id)
  const path = resolve(project, 'node_modules', mask & 1 ? '@s/root' : 'root')
  const pkg = {
    name: 'pkg', dependencies: { a: '*', absent: '1' }, optionalDependencies: { opt: '*' },
    bin: mask & 2 ? { tool: 'cli' } : undefined,
    [mask & 4 ? 'bundledDependencies' : 'bundleDependencies']: bundle,
  }
  const data = {
    'package.json': cached ? 'unreadable' : json(pkg), cli: 'text', alias: ['cli'],
    sub: { one: 'txt' }, 'notice.txt': 'notice', '.dot': 'text',
  }
  const dep = { name: 'a', dependencies: { '@scope/child': '*' } }
  const sub = { name: '@scope/child', optionalDependencies: { a: '*' } }
  const rootDeps = {
    unrelated: {}, opt: { 'package.json': 'not json' },
    '.bin': { run: 'contents', 'run.cmd': 'contents' },
    a: { 'package.json': json(dep) },
    '@scope': { child: { 'package.json': json(sub) } },
  }
  if (mask & 8) {
    sub.bin = { run: 'script' }
    rootDeps['@scope'].child['package.json'] = json(sub)
  }
  if (mask & 16) {
    rootDeps.a.node_modules = { '@scope': { child: { 'package.json': json({
      dependencies: { other: '*' },
    }) } } }
    rootDeps.other = { 'package.json': json({ name: 'other' }) }
  }
  if (mask & 32) {
    data.node_modules = rootDeps
  }
  write(project, { node_modules: { '.bin': { tool: ['../real'], real: 'exists',
    'tool.ps1': 'ps1', 'tool.cmd': ['../missing'] } } })
  write(path, data)
  const before = files(project)
  try {
    const cache = new Map(cached ? [[path + '/package.json', pkg]] : [])
    const result = api === original ? await api({ path, depth: 1, packageJsonCache: cache })
      : await api(path, cached ? pkg : undefined)
    assert.deepEqual(files(project), before)
    trace.push([json(pkg), new Set(result).size])
    return result
  } finally {
    fs.rmSync(project, { recursive: true })
  }
}

// A missing file can finish before a stat batch. JSON false is also
// cached upstream, while the adapter only caches usable manifests.
// Assert each order explicitly, including every path on both sides.
const ordering = async (contrast, modules, expected, actual) => {
  const path = resolve('ordered')
  write(path, { node_modules: modules })
  const before = files(path)
  try {
    const { js, candidate } = await contrast(async api => {
      const pkg = { bundleDependencies: ['a', 'b'] }
      const cache = new Map([[path + '/package.json', pkg]])
      const result = api === original ? await api({ path, depth: 1, packageJsonCache: cache })
        : await api(path, pkg)
      assert.deepEqual(files(path), before)
      assert.deepEqual(result, (api === original ? expected : actual)
        .map(p => resolve(path, 'node_modules', p)))
      return result
    })
    assert(!js.state.error && !candidate.state.error)
    assert.deepEqual(js.logs, candidate.logs)
  } finally {
    fs.rmSync(path, { recursive: true })
  }
}

const tests = async (compare, protect, contrast) => {
  let index = 0
  for (const bundle of [undefined, true, false, [], ['a', 'missing', 'a'], { a: '1' }]) {
    for (const cached of [true, false]) {
      for (let mask = 0; mask < 64; mask++) {
        const { state } = await compare(trial(index++, mask, bundle, cached))
        assert(!state.error)
      }
    }
  }
  for (const data of [null, { node_modules: 'contents' }, { node_modules: ['target'], target: {} },
    { 'package.json': '{', node_modules: {} }, { 'package.json': json({ name: 'pkg', bin: 'run' }) }]) {
    const path = resolve('case-' + index++)
    if (data) {
      write(path, data)
    }
    const { state } = await compare(api => api === original ? api({ path, depth: 1 }) : api(path))
    assert(!state.error)
  }
  await ordering(contrast, {
    a: { 'package.json': json({ name: 'a', bin: { run: 'run' } }) },
    b: {}, '.bin': { 'run.cmd': 'bin' },
  }, ['b', '.bin/run.cmd', 'a'], ['.bin/run.cmd', 'a', 'b'])
  await ordering(contrast, {
    a: { 'package.json': '{' }, b: { 'package.json': 'false' },
  }, ['b', 'a'], ['a', 'b'])
  for (const bad of [3, false, [], {}, ['entries', [null]], ['locate', [], [0]], ['bins', [[]]]]) {
    const { state } = await protect(() => call('arb.reifyContents', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
  for (const bad of [['locate', ['..'], [['..']]], ['bins', ['folder/bin']], ['bins', ['.']]]) {
    const { state } = await protect(() => call('arb.reifyContents', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFEPATH')
  }
}

run('arb-reify-contents', 'installed-package-contents', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
