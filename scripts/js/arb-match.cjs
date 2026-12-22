'use strict'

const assert = require('node:assert/strict')
const api = require('../../workspaces/arb-match.cjs')
const { compile } = require('../../workspaces/arb-selectors.cjs')
const { callSync } = require('../../workspaces/bridge.cjs')
const { run } = require('./arb-live.cjs')

const tests = async (compare, protect, contrast, Original) => {
  let conflicts = 0
  let hits = 0
  let misses = 0
  for (const rules of [
    [], ['a'], ['a@*'], ['a@^1.0', 'a@^2'], ['a@*', 'x', 'a', 'a@~1.2'],
    ['@s/p@^1.0', '@s/p@1', 'p@v1', 'a@>=0.0.0-0'], ['a@^1.2.3-beta', 'a@1.2.3'],
    ['a@^1 || ~2.0', 'a@1 - 2', 'a@>1.2', 'a@^1.2.3'],
  ]) {
    const raw = Object.fromEntries(rules.map((r, i) => [r, { dependencies: { ['d' + i]: '*' } }]))
    const original = new Original(raw)
    const compiled = compile(raw)
    assert.deepEqual(compiled, original.selectors)
    const check = async (name, version) => {
      const result = await compare((lib, effects) => {
        const js = lib === Original
        const rows = js ? original.selectors : compiled
        const probe = js ? original.wouldMatch(name, version) : lib.wouldMatch(rows, name, version)
        effects.push(probe)
        const rule = js ? original.match(name, version) : lib.match(rows, name, version)
        assert.equal(probe, rule !== null)
        if (probe) {
          assert.ok(rows.includes(rule))
        }
        return [rule, rows.indexOf(rule)]
      })
      if (result.state.error) {
        assert.equal(result.state.error.properties[1][0][3][1], 'EEXTENSIONCONFLICT')
        assert.equal(result.effects[0], true)
        conflicts++
      } else if (result.effects[0]) {
        hits++
      } else {
        misses++
      }
    }
    for (const name of ['a', '@s/p', 'p', 'x', '', 'A', null, undefined, {}]) {
      for (const version of [undefined, null, 1, '', 'no', '0.0.0', '1.2.3', 'v1.3.4',
        '1.2.3-beta.2', '1.2.3+abc', '2.0.0', '3.4.5']) {
        await check(name, version)
      }
    }
    for (const rows of [compiled, original.selectors]) {
      rows.reverse()
      for (const row of rows) {
        row.key = 'duplicate'
      }
    }
    await check('a', '1.2.3')
    await check('a', '2.0.0')
    for (const rows of [compiled, original.selectors]) {
      rows.push({ key: 'edited@*', name: 'edited', range: null, ext: {} },
        { key: 'edited', name: 'edited', range: null, ext: {} })
    }
    for (const version of [null, undefined, 123, ['1.0.0'], false, {}, 'raw', '$&']) {
      await check('edited', version)
    }
  }
  assert.ok(conflicts > 64 && hits > 30 && misses > 500)
  for (const data of [null, [false, [[]], '', ''], [false, [[1, 'x', null]], 'x', ''],
    [true, [['x', 'x', false]], 'x', ''], [true, [], 0, ''], [false, [], 'p', null]]) {
    const result = await protect(() => callSync('arb.match', data))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-match', 'package-extensions', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
