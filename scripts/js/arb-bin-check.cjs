'use strict'

const assert = require('node:assert/strict')
const { resolve, relative, dirname } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { write, files } = require('./arb-tree.cjs')
const { check } = require('../../workspaces/arb-bin-check.cjs')
const original = old('@npmcli/arborist/lib/arborist/rebuild.js')(class {})
const preflight = Symbol.for('checkBins')
const current = class {
  [preflight] (node) { return check(this, node) }
}

const trial = (path, meta, mask) => async (Api, effects) => {
  const arb = new Api()
  arb.options = { get force () { effects.push('force'); return !!(mask & 2) } }
  const pkg = structuredClone(meta)
  const previous = pkg.bin
  const node = {
    get globalTop () { effects.push('globalTop'); return !!(mask & 1) },
    get path () { effects.push('path'); return path },
    get package () { effects.push('package'); return pkg },
  }
  try {
    return await arb[preflight](node)
  } finally {
    effects.push([pkg, Object.keys(pkg), previous === pkg.bin])
  }
}

const tests = async (compare, protect) => {
  const bins = [
    null, undefined, false, 42, {}, '', 'cli', './dir/cli', ['a/cmd', 'b/cmd'],
    ['bin/cmd', true], ['cmd/', 'cli', 'file:doc'], { cmd: 9 }, { cmd: 'a:b' },
    { '@scope/cmd': 'lib/cmd', '': 'other', ignored: false, cmd: 'bin/cmd' },
    { 'foo\\cmd': './docs/../scripts/run', 'a:b:c': 'bin\\c', cmd2: ['/usr'] },
    { '.': 'dot', '..': 'parent', '': '', 'x/.': 'else', 'y': '/', z: 'dir/' },
    { 'a:cmd': 'sub/../file', '/': 'abc', n: '..', 'a/b': 'file:' },
    { '8': 'eight', '4': 'four', cmd: '', '01': 'one' },
    { constructor: 'index.js', toString: 'index.js' },
  ]
  let id = 0
  for (const folder of ['pkg', '@s/alias']) {
    for (const kind of ['missing', 'regular', 'directory', 'same', 'child', 'upper', 'sibling', 'other']) {
      const base = resolve('prefix-' + ++id)
      const path = resolve(base, 'lib/node_modules', folder)
      const target = resolve(base, 'bin/cmd')
      const rel = relative(dirname(target), path)
      const types = {
        missing: null, regular: 'keep', directory: {}, same: [rel], child: [rel + '/old'],
        upper: [path.toUpperCase() + '/old'], sibling: [rel + '-other/file'], other: ['../other'],
      }
      write(base, { bin: types[kind] === null ? {} : { cmd: types[kind] } })
      write(path, { 'package.json': '{}' })
      const before = files(base)
      for (const bin of bins) {
        for (const name of ['@scope/cmd', undefined]) {
          for (let mask = 0; mask < 4; ++mask) {
            const { state, effects } = await compare(trial(path, { name, bin }, mask))
            if (mask !== 1) {
              assert(!state.error)
              assert.equal(effects.length, mask & 1 ? 3 : 2)
            } else if (bin === 'cli' && name) {
              const conflict = ['regular', 'directory', 'sibling', 'other'].includes(kind)
              assert.equal(!!state.error, conflict)
              if (conflict) {
                assert.equal(state.error.message, 'EEXIST: file already exists')
              }
            }
          }
        }
      }
      assert.deepEqual(files(base), before)
    }
  }
  for (const invalid of [false, 0, [], 'check', ['clean', {}], ['clean', [null]], ['clean', [['a', 1]]]]) {
    const { state } = await protect(() => call('arb.binCheck', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-bin-check', 'arborist/rebuild', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
