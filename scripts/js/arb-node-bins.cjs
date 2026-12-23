'use strict'

// test/node.js, bin paths and binPaths, but global. Use the original
// bin-links platform switch on a POSIX host in two fresh module loads.
// This checks name and suffix selection, not the Windows path module.
const assert = require('node:assert/strict')
const { dirname, sep } = require('node:path')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const bins = require('../../workspaces/arb-node-bins.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const id = old.resolve('@npmcli/arborist/lib/node.js')
const dir = dirname(dirname(createRequire(id).resolve('bin-links'))) + sep
const original = platform => {
  const env = '__TESTING_BIN_LINKS_PLATFORM__'
  const previous = process.env[env]
  const saved = []
  try {
    process.env[env] = platform
    for (const key of Object.keys(require.cache)) {
      if (key === id || key.startsWith(dir)) {
        saved.push([key, require.cache[key]])
        delete require.cache[key]
      }
    }
    return old(id)
  } finally {
    if (previous === undefined) {
      delete process.env[env]
    } else {
      process.env[env] = previous
    }
    for (const [key, value] of saved) {
      require.cache[key] = value
    }
  }
}
const real = [original('linux'), original('win32')]
const native = [bins(false), bins(true)]
const invoke = (pkg, path, parent, global, top) => (impl, effects) => {
  const source = structuredClone(pkg)
  const receiver = { path, parent, global, globalTop: top, get package () { effects.push('read'); return source } }
  const values = impl.map(C => Object.getOwnPropertyDescriptor(C.prototype, 'binPaths').get.call(receiver))
  assert.deepStrictEqual(source, pkg)
  return values
}
const tests = async (compare, protect) => {
  const fields = [undefined, {}, false, 7, '', 'x', [], ['bin/a', 'bin/b', 'other/a'], ['dir/a/', 'dir/b'],
    ['x', 1], { 'a/b': 'z', 'b': 'bin', '@s/p': 'p', 'x:y': 'v', 'y\\z': 'q', 'blank': '' },
    { '001': 'b', '3': 'ok', '10': 'b', 'a/1': 'c', 'x': 1, 'dir/': 'name', 'dot': '.', 'empty': '/' },
    { '*': 'lib', 'a_b': 'v', 's/δ': './target', 's/a': 'v', 'a': null }]
  const manuals = [undefined, 'a.1', [], ['foo.1', 'dir/b.7.gz'], ['p.001', 'q.xyz'], ['a', 'b.1'],
    ['.1'], ['dir/.1'], ['d.e.0.gz', 'e.23'], ['c.1', null], ['a\n.2'], ['same.2', 'same.2']]
  const paths = ['/p/node_modules/a', '/p/lib/node_modules/@s/a', '/a/node_modules/b/node_modules/a',
    '/p/lib/node_modules/a', '/outside/dir', '/']
  for (const path of paths) {
    for (const bin of fields) {
      for (const man of manuals) {
        for (const mode of [0, 1, 2, 3, 4]) {
          await compare(invoke({ name: mode === 2 ? null : '@s/name', bin, man }, path, mode !== 0,
            !!(mode & 1), !!(mode & 2)))
        }
      }
    }
  }
  for (const name of [null, '', undefined, 'a', '@s/name']) {
    await compare(invoke({ name, bin: 'tool.js' }, paths[0], true, false, false))
  }
  for (const first of ['bad', 'tool.1', null, 1.2]) {
    await compare((impl, effects) => {
      const man = [first, 'other.2']
      Object.defineProperty(man, 1, { get () { effects.push('second'); return 'other.2' } })
      return Object.getOwnPropertyDescriptor(impl[0].prototype, 'binPaths').get.call({
        package: { name: 'a', bin: 'app', man }, path: paths[3], global: true, globalTop: true, parent: {},
      })
    })
  }
  for (const data of [false, [], [true, false, [[1, 'file']], []], [false, false, {}, []], [true], [true, false, [[1, 'file']]], ['page', 1]]) {
    const { state } = await protect(() => call('arb.nodeBins', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-node-bins', 'node', native, tests, real)
  .catch(error => { console.error(error); process.exitCode = 1 })
