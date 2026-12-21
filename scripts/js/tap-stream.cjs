'use strict'

const t = require('tap')
const { JSONStream } = require('../vnpm-adapter/workspaces/json-stream.cjs')

t.test('stream dispositions and user mapping', async t => {
  const mapped = new JSONStream('items', (v, [key]) => key ? 'value:' + v : null)
  t.equal(mapped.write('[1,'), false)
  mapped.end(Buffer.from('null,2]'))
  t.same(await mapped.collect(), ['value:2'])
  const direct = new JSONStream('items')
  direct.end('[{"__proto__":{"test":true}},0,false]')
  const [record, zero, flag] = await direct.collect()
  t.equal(Object.getPrototypeOf(record), Object.prototype)
  t.same(Object.keys(record), ['__proto__'])
  t.equal(zero, 0)
  t.equal(flag, false)
  const pairs = new JSONStream('pairs')
  pairs.end('{"x":1,"x":2,"nil":null}')
  t.same(await pairs.collect(), [['x', 1], ['x', 2]])
})

t.test('streamed search with metadata', async t => {
  for (const kind of ['package', 'detailed']) {
    const parser = new JSONStream(kind)
    const events = []
    for (const event of ['header', 'footer']) {
      parser.on(event, data => events.push([event, data]))
    }
    const objects = [{ package: { date: '2001-02-03' } }, { package: { name: 'q' } }]
    parser.write(JSON.stringify({ info: 2, objects, after: 'done' }))
    parser.end()
    t.same(events, [['header', { info: 2 }], ['footer', { after: 'done' }]])
    objects[0].package.date = new Date('2001-02-03')
    t.same(await parser.collect(), kind === 'package' ? objects.map(o => o.package) : objects)
  }
})

t.test('stream errors', async t => {
  for (const mode of ['write', 'end']) {
    const parser = new JSONStream('pairs')
    const errors = []
    parser.on('error', e => errors.push(e))
    parser[mode]('!bad')
    t.equal(errors.length, 1)
    t.equal(errors[0].name, 'JSONStreamError')
    t.type(errors[0], JSONStream.JSONStreamError)
    parser.write(23)
    t.type(errors[1], TypeError)
  }
})

t.test('a data handler may finish the containing array', async t => {
  const parser = new JSONStream('items')
  const seen = []
  parser.on('data', value => {
    seen.push(value)
    parser.write(']')
  })
  parser.write('["last"')
  parser.end()
  t.same(seen, ['last'])
})

t.test('errors during mapping are delivered to the caller', async t => {
  const failure = new Error('mapper refused item')
  const parser = new JSONStream('items', () => { throw failure })
  const data = parser.collect()
  parser.end('[123]')
  await t.rejects(data, failure)
})
