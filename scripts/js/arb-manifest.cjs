'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { join, resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const api = require('../../workspaces/arb-manifest.cjs')

const observe = (dir, text) => async (impl, effects) => {
  const file = join(dir, 'package.json')
  if (text !== null) {
    fs.writeFileSync(file, text)
  }
  try {
    const { content, path } = await impl.normalize(dir)
    const symbols = Object.getOwnPropertySymbols(content).map(key => [String(key), content[key]])
    return [path, content, symbols, Object.keys(content), Array.isArray(content.scripts) && Object.keys(content.scripts)]
  } finally {
    if (text !== null) {
      assert.equal(fs.readFileSync(file, 'utf8'), text)
      effects.push(fs.statSync(file).mode)
    }
  }
}

const sample = mask => {
  const pkg = {
    name: mask & 1 ? '@org/name' : 'pkg', version: mask & 2 ? '1.2.3' : '',
    _old: 'drop', _id: 'old', _f: 0,
    scripts: [{ preinstall: 'text', prepare: true, postinstall: null }, [1, 'two', true], null, false][mask >> 2 & 3],
    dependencies: { x: '1', y: '2' }, optionalDependencies: mask & 16 ? { x: '2' } : undefined,
    funding: mask & 32 ? 'https://example.test/project' : '',
    [mask & 64 ? 'bundleDependencies' : 'bundledDependencies']: [false, true, { a: 1 }, ['y']][mask >> 7 & 3],
    overrides: mask & 512 ? {} : { x: '2' },
    bin: [false, './bin/tool', ['dir/a', 'dir/b', 'other/a'], { 'dir/a': 'x', bad: 0 }][mask >> 10 & 3],
    nested: { _keep: true },
  }
  const raw = JSON.stringify(pkg, null, [0, 2, 4, '\t'][mask >> 5 & 3])
  return (mask & 4 ? '\uFEFF' : '') + (mask & 8 ? raw.replaceAll('\n', '\r\n') : raw)
}

const tests = async (compare, protect) => {
  const dir = resolve('pkg')
  fs.mkdirSync(join(dir, 'bin', 'sub'), { recursive: true })
  for (const path of ['bin/a', 'bin/b', 'bin/.old', 'bin/sub/c', 'bin/sub/b']) {
    fs.writeFileSync(join(dir, path), 'metadata')
  }
  await compare(observe(dir, null))
  for (let mask = 0; mask < 4096; ++mask) {
    const { state } = await compare(observe(dir, sample(mask)))
    assert.equal(state.error, undefined)
  }
  for (const bin of ['bin', './bin', 'bin/sub', 'bin/missing', '', 1, false, null, 'bin\\\\sub']) {
    await compare(observe(dir, JSON.stringify({ name: 'x', version: '1', directories: { bin } })))
  }
  for (const text of ['bad', '{', '{ "x": }', '', 'true', 'null', 'false', '0', '123', '"text"', '[]', '[1]',
    '{}', '{"scripts":{}}', '{"bin":[1]}', '{"name":"x","bin":"file"}', '{"bin":true}', '{"funding":"ok"}',
    '{"name":"x","version":"1","scripts":["a",null,1]}', '{"name":"x","bin":{"x":"a:b"}}']) {
    await compare(observe(dir, text))
  }
  for (const input of [[], {}, true, ['folder', 0], ['normalize', [], null], ['normalize', {}, false],
    ['normalize', {}, 'bin', [1]], ['normalize', null, 'bin', []]]) {
    const { state } = await protect(() => call('arb.manifest', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-manifest', 'manifest', api, tests, old('@npmcli/package-json'))
  .catch(error => { console.error(error); process.exitCode = 1 })
