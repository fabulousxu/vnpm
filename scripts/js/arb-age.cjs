'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const Native = require('../../workspaces/arborist/lib/release-age-exclude.js')
const { call } = require('../../workspaces/arb-client.cjs')

const names = ['p', 'q', 'react', 'react-dom', '@org/p', '@org/utils', '.', '..', '.x', '!x', '#q', 'xx',
  'x1', 'beta-1', '/p', 'p/', 'p//', 'a/p', 'a//p', 'a/b/p', 'µ', '😀', '😀😀', 'ab', 'a', 'b', 'bxx', '@org/.x',
  'p1', 'p2', 'p04', 'p0', 'ppp', '[]', 'b.d', '!', '(', 'c()', 'bar', 'A', 'ABC', '_', '%', ' a', 'a ', '[foo]',
  'p(a)', 'p(b)', '!react', '@a/p', '@b/p', '@s/a1', 'p-2', 'p-beta', 'p-rc', 'a,b']
const patterns = ['!q', '#q', '!(*q)', '@(p|q)', '?(p)', '*(p)', '**', '**/*', '*/**', 'p/**', '@org/**',
  '@org/**/p', '**/p/**', 'p/**/**', 'p/', '//p', '/p', 'p//', '.', '..', '.*', './*', 'a//p', 'a/../p',
  'a/./p', '**/..', '@org/{p,u*}', '{p,re*}', '{p,react-*,@org/*}', '{a..c}*', 'x{1..3}', '[!a]', '[a-z]',
  '[z-a]', '[[:alpha:]]', '[.]*', '\\.*', '**/.*', '?', '??', '\\*', '', '*', 'p', '@org/p', '???', '****',
  '**/**', '*/p', '**/p', '**/*/p', 'a/**/p', '**/a/**', '**/p/', '**/', '?.*', '*/**/p', '*/*/*',
  '\\!react', '!(p|q)', '?(a|b)', '*(a|b)', '+(a|b)', '@?(a|b)', '?(a)', '*(a)', 'p{1..4}', 'p{01..05}',
  'p{4..0..2}', 'p-{beta,rc}', 'p{-*,0}', '{p*,react}', '@{a,b}/p', '{p,{q,b*}}', '{*,@org/*}',
  '[ab]', '[0-9]', '*[0-9]', '[^a-z]', '[!a-z]*', 'p[[:digit:]]', '[[:alnum:]]*', '[[:upper:]]',
  '[[:lower:]]', '[[:space:]]*', '[[:punct:]]', '??*', '??-?', 'a*/*', '#*', '\\#q', 'p\\*', '*\\(*)',
  'p\\?', '\\[foo\\]', 'p[', '[]', '[!]', '[^]', '\\', '**/*/**', '**/*/p/**', '*/../p', 'a/**/../p',
  '!@org/*', '@org/!(p)', '@org/@(p|utils)', '/**', './**', '@org/{*,x}', 'a\\,b', 'abc//**', 'a{b,c}',
  'p{a,b}x', '{a\\,b,c}', '*{1,2}*', '**/p/**/q', '*a*', '[A-Z]*', '*.', 'p+*', '*\\', '*?*']

const edgeNames = names.concat('é', 'Ω', 'ǅ', 'Ⅲ', '\u2028', '\v', '\u0085', '\u00A0', '\u200B',
  '\uFEFF', '\u0300', '\u0000', '٢', '𐐀', '😀x', '𝟡', '--', '-', '^', '\\', '@foo/x', '@a/a', '@org/a',
  '..x', '@a/.', '@org/..', '@org/', '/', '///', '@org//p', 'p-1', 'p-01', 'p001', 'p3', 'p11', '0',
  '-2', 'p-0', 'p02', '🍒')
const edgePatterns = []
for (const cls of ['alnum', 'alpha', 'ascii', 'blank', 'cntrl', 'digit', 'graph', 'lower', 'print',
  'punct', 'space', 'upper', 'word', 'xdigit']) {
  edgePatterns.push('[[:' + cls + ':]]', '[![:' + cls + ':]]', '[[:' + cls + ':]]*')
}
edgePatterns.push('[]a]', '[^z-a]', '[!]', '[-]', '[\\-]', '[]]', '[!]]', '[p-p]', '[!a-dq-p]',
  '[^z-a0-5]', '[a--]', '[a-]', '[-a]', '[.]', '[..]', '[.]?', '[\\.]*', '[.a]*', '[!a]*', '[\\x61]',
  '[a-[:digit:]]', '[[:digit:]-z]', '[\\b]', '[😀]', '[!😀]', '[😀-😻]', '😀?', '😀*', '@org/**/',
  '**//**', '**/**/**', '**/./**', '*/..', '**/*/**', '*/**/*', '/**/**', '../p', 'q/../p', 'q/../**',
  '*/../**', '**/../**', '**/.*', '**/..', '**/.', '**/*/..', '@org/../**', '@org/.//*', '**/.*/**',
  '**/**/p', 'p/**/**/**', '/../p', 'p{1..4..0}', 'p{1..3..02}', 'p{01..-2}', 'p{-02..2}', 'p{1..-1}',
  'p{1..2..-1}', 'p{1..5..-2}', 'p{,}', 'p{a,}', '{,p}', '{*,}', '{,**}', 'p{{,}}', '{{p,q}}',
  '{a,{b,c},p}', '{p,{q,{x,y}}}', '{1..2}p', 'p{1..}', '{x..A}', '{z..-a}', '{..}', '{..,p}', '{}{p,q}',
  '\\{p,q}', '{p,\\*}', 'p\\{1..3}', 'p{1,\\,2}', 'p{1,{02..10..2}}', 'p{001..003..2}', '{.x,.}',
  'p{1..3}.js', '@{org,a}/**', '{*,@org}/**', '@org/{.x,*}', '[a-z]*/*', '*/*/*', '?(.x)', '[p[]', '[*]',
  '[?]', '!**', '!**/*', '\\**', '?*?', '*?*?', '*.*', '.*.', '.*/*', '**/*.x', '**/{.,..}', '**/{,.}',
  '{/,}p', 'a**/**/p', '*/**/', '*/', '*/**/*/**', '*/**/.', 'p/**/..', 'p/**/../**', '@*/**/..',
  'p{1..3..}', '{,}', '{.,}*')

const tests = async (compare, protect) => {
  for (const pattern of edgePatterns) {
    for (const name of edgeNames) {
      await compare(api => api.isReleaseAgeExcluded(name, [pattern]))
    }
  }
  for (const pattern of patterns) {
    for (const name of names) {
      await compare(api => api.isReleaseAgeExcluded(name, [pattern]))
    }
  }
  const id = Symbol('id')
  const obj = {}
  const max = 'x'.repeat(65536)
  const large = max + '!'
  const invalid = [1, false, '', null, {}, new Set(['p']), 'p', ['p'], ['*'], [''],
    [id], [null], [undefined], [obj], Array(2), [0], ['p', id], ['q', id], [max], [large], ['p', large]]
  for (const name of [false, 0, '', undefined, null, 1, id, obj, 'p', 'x', max, large]) {
    for (const list of invalid) {
      await compare(api => api.isReleaseAgeExcluded(name, list))
    }
  }

  for (const [name, pattern] of [
    ['p', '[[:graph:]]'], ['-', '[[:punct:]]'], ['μ', '[[:alpha:]]'], ['\t', '[[:blank:]]'],
    ['1', '[[:xdigit:]]'], ['雪', '[[:ascii:]]'], ['٣', '[[:digit:]]'], ['😀', '[[:print:]]'],
    ['𐐀', '[[:upper:]]'], ['\u0000', '[[:cntrl:]]'], ['a', '[[:bogus:]]'], ['a', '[[:word:]]'],
    ['p01', 'p{001..-2}'], ['p-1', 'p{1..-3}'], ['p2', 'p{0..5..-2}'], ['b', '{d..a}'],
    ['@n/p', '@{m,n}/{q,p}'], ['p', 'x/../p'], ['@n/p', '@n/@p/../p'],
    ['a', '{a,b}{,c}'], ['x', '{x,{a,b}}'], ['#', '[#]'], ['\n', '[[:space:]]'],
    ['😀', '😀'.repeat(32768)], ['😀', '😀'.repeat(32769)],
  ]) {
    await compare(api => api.isReleaseAgeExcluded(name, [pattern]))
  }

  for (const first of ['p', 'p*', 'q', 'q*', null]) {
    await compare((api, effects) => {
      const list = Array(4)
      Object.defineProperty(list, 1, { get () { effects.push(1); return first } })
      Object.defineProperty(list, 3, { get () { effects.push(3); throw new Error('invalid tail') } })
      return api.isReleaseAgeExcluded('p', list)
    })
  }
  for (const spec of [null, undefined, '', 0, false, true, {}, { type: 'alias' }, { name: 'x' },
    { type: 'alias', subSpec: {}, name: 'x' }, { type: 'alias', subSpec: { registry: true }, name: 'x' }]) {
    await compare(api => api.trustedSpecName(spec))
  }
  for (const type of ['alias', 'tag', 'directory']) {
    for (const flag of [true, false, 'yes', 0, {}]) {
      for (const fail of ['', 'subSpec', 'registry', 'name', 'self']) {
        await compare((api, effects) => {
          const read = (key, value) => {
            effects.push(key)
            if (key === fail) {
              throw new Error('read ' + key)
            }
            return value
          }
          const target = {
            get name () { return read('name', 'real') },
            get registry () { return read('registry', flag) },
          }
          return api.trustedSpecName({
            get name () { return read('self', 'alias') },
            get type () { return read('type', type) },
            get subSpec () { return read('subSpec', target) },
          })
        })
      }
    }
  }
  for (const bad of [null, ['route', false, 1], ['check'], ['check', true, 'x'], ['check', 'x', 1], 0]) {
    const { state } = await protect(() => call('arb.age', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
  for (const pattern of ['p{1..200000}', 'p{1..1000}{,a}{,x}{,a}{,x}{,a}{,x}{,a}', 'p{1..999999999999999999999999}']) {
    const { state } = await protect(api => api.isReleaseAgeExcluded('p1', [pattern]))
    assert.deepEqual(state.value, ['boolean', false])
  }
}

run('arb-age', 'release-age-exclude', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
