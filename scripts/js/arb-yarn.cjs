'use strict'

// workspaces/arborist/test/yarn-lock.js, including live entries, partial
// parser state on failure and repeated references to the same node.
const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arborist/lib/yarn-lock.js')

const view = lock => {
  const all = [...new Set(lock.entries.values())]
  return [[...lock.entries].map(([k, v]) => [k, all.indexOf(v)]),
    all.map(v => [v, v.toString()]), all.indexOf(lock.current), String(lock.subkey), lock.toString()]
}

const read = (raw, buffer, custom) => (C, effects) => {
  const lock = new C()
  if (custom) {
    lock.splitQuoted = function (text, delimiter) {
      effects.push([text, String(delimiter)])
      return C.prototype.splitQuoted.call(this, text, delimiter)
    }
  }
  try {
    assert.equal(lock.parse(buffer ? Buffer.from(raw) : raw), lock)
  } finally {
    for (const value of lock.entries.values()) {
      assert.equal(Object.getPrototypeOf(value), C.Entry.prototype)
    }
    effects.push(shape(view(lock)))
  }
  return [lock.current, typeof lock.subkey, Object.keys(lock)]
}

const output = (atom, where) => C => {
  const entry = new C.Entry(['a', 'a', 'Z', '@s/pkg', 'x@*'])
  entry.resolved = 'file:../../local'
  entry.name = 'a'
  entry.dependencies = { two: 'next', one: '^1' }
  entry.optionalDependencies = {}
  entry.version = '1.0.0'
  entry.registry = 'local'
  if (where === 'spec') {
    entry.addSpec(atom)
  } else if (where === 'value') {
    entry.dependencies['tr ue'] = atom
  } else {
    entry[where] = atom
  }
  return entry.toString()
}

const make = (group, id, bits) => ({
  name: 'item', depth: id, package: { dependencies: { dep: '^' + id },
    optionalDependencies: bits & 8 ? { opt: '*' } : null },
  edgesIn: group.map(spec => ({ spec })), children: new Map(), fsChildren: new Set(),
  version: bits & 1 ? '1.0.0' : bits & 8 ? '2.0.0' : '',
  integrity: bits & 2 ? 'fixture-a' : bits & 16 ? 'fixture-b' : '',
  resolved: bits & 4 ? 'file:../x' : bits & 32 ? 'file:../y' : '',
  isLink: !!(bits & 8), path: '/app/node_modules/item', root: { path: '/app' },
})

const merge = (a, b, group) => (C, effects) => {
  const tree = make([], 0, 0)
  const prior = make(['b'], 1, a)
  const other = make(['d'], 1, b)
  const next = make(group, 2, b)
  const extra = make(['e', 'a', 'c'], 3, a)
  tree.children.set('other', other).set('prior', prior)
  tree.fsChildren.add(next)
  prior.fsChildren.add(extra)
  other.children.set('next', next)
  next.children.set('cycle', tree)
  const lock = new C()
  const ids = [tree, prior, other, next, extra]
  lock.addEntryFromNode = function (node) {
    const result = C.prototype.addEntryFromNode.call(this, node)
    effects.push([ids.indexOf(node), [...this.entries.keys()]])
    return result
  }
  assert.equal(lock.fromTree(tree), lock)
  assert.equal(effects.length, new Set(ids).size)
  const data = lock.entryDataFromNode(prior)
  assert.equal(data.dependencies, prior.package.dependencies)
  return view(lock)
}

const tests = async (compare, protect) => {
  await compare(C => [Object.getOwnPropertyNames(C), Object.getOwnPropertyNames(C.prototype),
    C.Entry.name, Object.getOwnPropertyNames(C.Entry.prototype)])
  await compare(C => new C().toString())
  const texts = ['', ':', '  invalid', '  sub:', '# only', '    x y', '  k v', 'x:', '"x, y":',
    '  name 1', '  version "1.2.3"', '  resolved "https://registry.invalid/url#abc"',
    '  resolution "with spaces"', '  uid ', '  a b c', '  a\u2028b c', '  a "x ', '  dependencies:',
    '    k v', '    k v ', '    k "v  x"', '    "true-x" "a, b"', '   wrong', 'x\r  key value',
    'x@1, "x@2, x@3":', 'a@1,   "b":', '  extra:\n    first one\n    second two']
  for (const raw of texts) {
    for (const prev of ['', '# 😀\na@1:\n', 'x@1, x@2:\n  dependencies:\n']) {
      for (const ending of ['', '\n', '\r\n']) {
        for (const custom of [false, true]) {
          await compare(read(prev + raw + ending, !!ending, custom))
        }
      }
    }
  }
  for (const delim of [' ', /, */, ':', '|']) {
    for (const sep of [' ', ', ', ':', '|']) {
      for (const first of ['x', '', '"', '"quoted"', ' "start', 'one"', '"first']) {
        for (const next of ['y', 'end"', 'part\\\\"', '"', '\n', 'ok\\"', 'b""', '']) {
          await compare(C => new C().splitQuoted(first + sep + next + sep + ' last', delim))
        }
      }
    }
  }
  for (const value of ['x', 'X.y', 'true', 'trueish', 'false-y', '1', '@s/n', 'x:c',
    'a,b', 'xa[b]', 'x\\\\', 'x"', 'a b', 'é', '😃', 'δ', '', '\t', '\u00a0', true,
    false, undefined, null, 1, 0, -1, 1e-8, 1e25, NaN, Infinity, [], {}, ['v']]) {
    for (const field of ['spec', 'value', 'integrity', 'version', 'extra']) {
      await compare(output(value, field))
    }
  }
  for (let a = 0; a < 64; a++) {
    for (let b = 0; b < 64; b++) {
      await compare(merge(a, b, ['a', 'b', 'c', 'd', 'e']))
    }
  }
  for (const data of [[], false, ['scan', 0], ['split', [2]], ['entry', [[]], []],
    ['entry', [], [['x', [true]]]], ['entry', [], [['x']]], ['file', [42]]]) {
    const { state } = await protect(() => call('arb.yarn', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-yarn', 'yarn-lock', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
