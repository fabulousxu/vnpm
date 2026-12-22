'use strict'

const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const Definition = require('../../workspaces/config/lib/definitions/definition.js')
const tag = '@npmcli/config/lib/definitions/definition.js'

const tests = async (compare, protect) => {
  const descriptions = ['', 'line1\n  line2\n    line3\n  line4  ', '\ufeff\u2000line\u2002end\u00a0',
    'a  b  c\nd    a    b     c\r\n\td\te\n   f', 'a'.repeat(99) + ' another word',
    '\n   standard paragraph\n   has\n   multiple lines\n\n   * bullet 1\n   * bullet 2',
    'text\n\n```js\n  const a = "a"   // extra spaces here\n\n*  no wrap here\n\n```\n\nlast paragraph',
    '```\nline\n\nline\n\nother\n   unclosed', '\n  * short\n  * ' + 'x y '.repeat(16) +
    '\n\n  one long line to wrap over multiple rows\n',
    '* not a ＊\n   * then a second item\n\n   ```js\n\n   const x = 1\n\n   ```',
    '十'.repeat(12) + ' 😀 😀 二 三 😀  now what', '👍🏽 💡🤔 '.repeat(10),
    'aaaa bbb cc dd x y z\n\n\n\n\n \tnew\n\n', 'aaaaabbbbb ccccc ddddeeeeeeeeeee',
    '```\n\nlong   words\n\n```\n\naaaaa b', '```js\n\nlong   words\n\n```\n\naaaaa b']
  const before = process.stdout.columns
  try {
    for (const n of [0, -1, -Infinity, NaN, undefined, null, '40', 19.9, 21.5, 43, 79, 80, 9000, 1e60, Infinity]) {
      process.stdout.columns = n
      for (const [i, description] of descriptions.entries()) {
        await compare(tag, C => {
          const def = new C('feature-flag', {
            type: i % 2 ? [Boolean, 'required', 'optional', Array] : Number,
            description, default: i % 2 ? false : 42,
            exclusive: [false, ['force', 'old-mode'], []][i % 3],
            deprecated: i % 2 ? 'old, try the\n    next version, it has other features' : '',
            envExport: !(i % 4),
          })
          return def.describe()
        })
      }
    }
  } finally {
    process.stdout.columns = before
  }
  for (const arg of [[], ['0', '', '', '', '', 1, null, true], ['bad', '', '', '', '', null, '', false]]) {
    const r = await protect(tag, () => call('config.help', arg))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-help.jsonl', { [tag]: Definition }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
