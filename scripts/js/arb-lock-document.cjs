'use strict'

// parse-conflict-json as called by workspaces/arborist/lib/shrinkwrap.js.
// Include symbols, JS syntax errors and both kinds of three-way edits.
const assert = require('node:assert/strict')
const { run, old } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const parse = require('../../workspaces/arb-lock-document.cjs')

const observe = input => (read, effects) => {
  try {
    const doc = read(input)
    const symbols = doc && Object.getOwnPropertySymbols(doc)
      .map(k => [Symbol.keyFor(k), Object.getOwnPropertyDescriptor(doc, k)])
    return [doc, symbols, JSON.stringify(doc)]
  } catch (error) {
    effects.push([String(error), Object.prototype.toString.call(error), error.systemError?.message ?? null])
    throw error
  }
}

const conflict = (base, ours, theirs, eol) => [
  '<<<<<<< main', JSON.stringify(ours), '||||||| base', JSON.stringify(base),
  '=======', JSON.stringify(theirs), '>>>>>>> next', '',
].join(eol)

const tests = async (compare, protect) => {
  const eols = ['\n', '\r\n', '\n\n', '\r\n\n', '\r']
  for (const eol of eols) {
    for (const indent of ['', ' ', '\t', '     ', '  '.repeat(9)]) {
      for (const bom of ['', '\uFEFF', '\uFEFF\uFEFF']) {
        for (const doc of ['{}', '[]', '{"x":true}', '[]' + eol, '{} ' + eol,
          '{' + eol + indent + '"dependencies": {"a":1}' + eol + '}',
          '[' + eol + indent + 'false]', ' []', '1e-10', '"text"', 'null', 'false']) {
          await compare(observe(bom + doc))
        }
      }
    }
  }
  for (const raw of ['', ' ', '0.', '{', '{]', '[', '[1,]', '1x', 'z', 'false3', 'fool',
    '[true false]', 'NaN', 'Infinity', 'undefined', '[object Object]', '"abc', '{"a":}',
    'a'.repeat(60), '{"a":[' + '1,'.repeat(34) + ']}', '{"a":1,}', '{"x":', '［',
    '["𐌀",]', '{\r\n"x":"𐌀",\n}', '<<<<<<< x\nbad\n=======\n{}\n>>>>>>> theirs',
    '{"x":"<<<<<<<"}', '{"x":"======="}', '{"x":">>>>>>>"}', null]) {
    await compare(observe(raw))
    if (raw !== null) {
      await compare(observe(Buffer.from(raw)))
    }
  }
  for (const eol of eols) {
    for (let n = 0; n < 256; n++) {
      const fields = m => ({ ...(m & 1 ? { a: 1 } : {}), ...(m & 2 ? { b: 2 } : {}),
        ...(m & 4 ? { c: 3 } : {}), ...(m & 8 ? { d: 4 } : {}) })
      const pkg = obj => ({ packages: { '': { dependencies: obj }, x: { version: '2.0.0' } } })
      await compare(observe(conflict(pkg({ a: 0, c: 3 }), pkg(fields(n)), pkg(fields(n >> 4)), eol)))
    }
  }
  for (const a of [[], [1], [1, 2], [2, 3], [2, 1, 4], [1, 2, 3, 4]]) {
    for (const b of [[], [1], [3, 2], [1, 2, 3], [4, 1, 2, 3]]) {
      for (const c of [[], [5, 6], [1, 2, 4], [1, 2, 3, 4]]) {
        await compare(observe(conflict({ a }, { a: b }, { a: c }, '\n')))
      }
    }
  }
  for (const triple of [[{}, { a: 1 }, {}],
    [{ a: { x: { y: 1 } } }, { a: { x: { y: 2 } } }, { a: false }],
    [{ a: { x: { y: 1 } } }, { a: { x: { y: 2 } } }, { a: { x: 42 } }],
    [{ a: { x: { y: 1 } } }, { a: { x: {} } }, { a: {} }],
    [{ list: [{ a: 0 }, { b: 1 }] }, { list: [{ a: 2 }] }, { list: [] }],
    [{ a: { b: { c: 1 } } }, { a: {} }, { a: {} }], [null, {}, {}], [{}, 1, {}],
    [{ x: { y: 1 } }, { x: { y: 2 } }, {}], [{}, { constructor: 'ignored' }, { a: 3 }]]) {
    await compare(observe(conflict(...triple, '\n')))
  }
  for (const data of [null, [], ['merge'], ['merge', 1], ['text', null]]) {
    const { state } = await protect(() => call('arb.lockDocument', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-lock-document', 'shrinkwrap', parse, tests, old('parse-conflict-json'))
  .catch(error => { console.error(error); process.exitCode = 1 })
