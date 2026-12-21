'use strict'

const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const search = require('../../workspaces/libnpmsearch')
const row = (name, date) => ({ package: { name, version: '1.2.3', date }, score: { final: 0.6 } })
const rows = [row('a', '2020-11-16T12:13:14.000Z'), null, row('b', 'invalid date'), row('c', ''), row('d')]
const payload = { time: '100ms', total: 4, objects: rows, footer: { last: 'd' } }
const ok = [200, payload]
const invoke = (stream, term, settings) => (fn, opts) => (stream ? fn.stream : fn)(term, { ...opts, ...settings })

async function check (compare, protect) {
  const sort = ['quality', 'popularity', 'maintenance', 'optimal', 'unrecognized', undefined, null, false,
    42, ['optimal']]
  const fields = { from: 7, limit: 0, quality: 0.2, popularity: false, maintenance: undefined }
  for (const stream of [true, false]) {
    for (const mode of sort) {
      for (const detailed of [false, true, 'false', undefined]) {
        for (const opts of [
          { ...fields, sortBy: mode, detailed },
          { opts: { ...fields, sortBy: mode, detailed } },
          { opts: { ...fields, sortBy: 'quality', detailed: true }, sortBy: mode, detailed, from: '0' },
          { opts: { sortBy: mode, detailed: !detailed }, quality: null, maintenance: 0, detailed },
        ]) {
          const res = await compare('search', invoke(stream, ['a', 'b'], opts), [ok])
          assert(!res.state.error)
          assert.equal(res.state.kind, stream ? 'stream' : 'promise')
          assert.equal(res.state.result[2], 4)
          assert.deepStrictEqual(res.state.result[1].map(field => field[0]), ['0', '1', '2', '3', 'dataLength'])
          assert.deepStrictEqual(res.state.result[1][4], ['dataLength', true, true, ['number', 0]])
        }
      }
    }
    for (const q of ['q', '', 'One Two', 'c++ #文😀', '%20 #?/+@', 0, -0, 1.5, Infinity, false,
      null, undefined, [], [null, true, 'all'], ['a', '@b/c', 'who:me'], {}, [{}, {}], 2n,
      { toString: () => 'stringified' }]) {
      for (const opts of [{}, { size: 10, from: 3.5, limit: 0 }, { limit: undefined, from: null },
        { opts: { from: 7 }, query: { text: 'ignored' } }, { limit: 'all', quality: [1, 'x'] },
        { limit: -1, popularity: { v: 0 }, maintenance: 2n }]) {
        await compare('search', invoke(stream, q, opts), [ok])
      }
    }
    for (const detailed of [false, true]) {
      const call = invoke(stream, '@fixture', { detailed, mapJSON: () => { throw new Error('must not run') } })
      for (const value of [[], {}, null, { objects: [] }, { total: 0, objects: [] }, { objects: rows },
        { objects: { item: rows[0] } }, { objects: rows, time: true }, { count: 0, meta: { object: true } },
        { objects: [null, null, rows[0]] }, { objects: [row('zero', 0), row('one', 1)] },
        { objects: [row('hack', true)] }, { a: [1, 2], objects: rows, after: ['a', 'b'] },
        'not JSON', '[{"objects":1}]', '{"objects":[', '{} {}']) {
        await compare('search', call, [[200, value]])
      }
      for (const status of [400, 401, 403, 404, 429, 500, 503]) {
        const failure = await compare('search', call, [[status, { error: 'fixture' }]])
        assert.equal(failure.state.error.name, 'HttpErrorGeneral')
      }
      await compare('search', call, [[307, '', { location: '/mock/new?view=search' }], ok])
      const offline = await protect('search', invoke(stream, 'text', { detailed, offline: true }))
      assert.match(offline.state.error.message, /cache/)
      const rejected = await protect('search', call, [[307, '', { location: '/other' }]])
      assert.match(rejected.state.error.message, /credential scope/)
      for (const invalid of [{}, { package: null }]) {
        const err = await protect('search', call, [[200, { objects: [invalid] }]])
        assert.equal(err.state.error.name, 'TypeError')
        assert.match(err.state.error.message, /reading 'date'/)
      }
    }
    for (const invalid of [Symbol('q'), [Symbol('q')], { toString: null }]) {
      const err = await compare('search', invoke(stream, invalid, {}))
      assert.equal(err.state.error.name, 'TypeError')
    }
    const badOptions = await compare('search', fn => (stream ? fn.stream : fn)('x', null))
    assert.equal(badOptions.state.error.name, 'TypeError')
    const props = await compare('search', (fn, opts, effects) => {
      const config = {
        ...opts,
        get opts () {
          effects.push('opts')
          return { get limit () { effects.push('nested:limit'); return 3 } }
        },
        get limit () { effects.push('limit'); return 1 },
        get sortBy () { effects.push('sortBy'); return 'popularity' },
      }
      return (stream ? fn.stream : fn)('getters', config)
    }, [ok])
    assert.deepEqual(props.effects, ['opts', 'nested:limit', 'opts', 'limit', 'sortBy'])
  }
  for (const detailed of [true, false]) {
    const first = '{"total":2,"objects":[' + JSON.stringify(rows[0]) + ','
    const last = JSON.stringify(rows[2]) + '],"footer":"ok"}'
    const outcome = await compare('search', invoke(true, 'query', { detailed }), [[200, first, {}, last]])
    assert.deepStrictEqual(outcome.state.events.slice(1).map(ev => ev[0]),
      ['header', 'data', 'data', 'footer', 'end'])
  }
}
runCases('search.jsonl', { search }, check).catch(error => {
  console.error(error)
  process.exitCode = 1
})
