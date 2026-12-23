'use strict'

// workspaces/arborist/test/query-selector-all.js. Both implementations
// select from the very same live inputs. Return identity indices, not IDs.
const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arb-query-plan.cjs')(() => ({}))
const Node = old('@npmcli/arborist/lib/node.js')
const Link = old('@npmcli/arborist/lib/link.js')
const calc = old('@npmcli/arborist/lib/calc-dep-flags.js')
const graph = flags => {
  const r = new Node({ path: '/p', pkg: { name: 'r', version: '1.0.0', private: true,
    dependencies: { a: '1', missing: '2' }, optionalDependencies: { b: '*' }, devDependencies: { c: '*' },
    bundleDependencies: ['a'] } })
  const a = new Node({ parent: r, name: 'a', pkg: { name: 'alias', version: flags & 1 ? '2.0.0' : '1.1.0',
    dependencies: { other: '*', c: '*' } } })
  const c = new Node({ parent: r, name: 'c', pkg: { name: 'c', version: '1.2.3',
    peerDependencies: { a: '*' }, dependencies: flags & 2 ? { other: '*' } : {} } })
  const b = new Node({ path: '/p/b', root: r, isInStore: !!(flags & 4),
    pkg: { name: 'b', version: '1.0.0', dependencies: { c: '^1.0.0' } } })
  if (flags & 8) {
    r.workspaces = new Map([['b', '/p/b']])
  }
  const link = new Link({ name: 'b', parent: r, target: b })
  new Node({ parent: r, name: 'other', pkg: { name: 'other', version: '2.0.0' } })
  new Node({ parent: r, name: '@s/x', pkg: { name: '@s/x', version: '2.0.0' } })
  calc(r)
  return [r, a, c, b, link]
}
const query = (inputs, scope, text) => async (select, effects) => {
  const inventory = [...inputs[0].inventory.values()]
  const selected = select(scope, text)
  assert.ok(selected instanceof Promise)
  const nodes = await selected
  const result = nodes.map(n => {
    if (n.queryContext.missing) {
      const [edge] = n.edgesIn
      return [n.pkgid, n.location, edge.name, edge.spec, inventory.indexOf(edge.from), n.queryContext]
    }
    assert.ok(inventory.includes(n))
    return inventory.indexOf(n)
  })
  effects.push([text, inventory.indexOf(scope), nodes.length, new Set(nodes).size])
  return result
}
const tests = async (compare, protect) => {
  const simple = ['', ' ', false, null, 12, '*', ':scope', ':root', ':link', ':empty', ':private',
    ':overridden', ':invalid', ':deduped', ':extraneous', ':missing', ':root > :missing', '.bundled',
    '.dev', '.prod', '.workspace', '.optional', '.peer', '.dev.optional', '#@s/x', '#a', '#alias',
    ':type()', ':type(registry)', ':type(version)', ':type(directory)', ':type(range)', ':type(tag)',
    ':has', ':has()', ':is', ':is()', ':not', ':not()', ':not(:not(:link))', ':is(:scope)',
    ':has(:scope)', ':has(> #c)', ':has(#none, > #c)', ':root, > *', '#no,', ',#no', ':root, :scope',
    ':root > *:not(.dev)', ':is(.optional, .prod) > *', ':root > :has(* > #c)',
    '.unknown', ':unknown', 'tag', '[oops', '(', ':type', ':attr(foo)', '#a, :bad', ':has(bad)']
  for (let flags = 0; flags < 16; flags++) {
    const inputs = graph(flags)
    for (const scope of inputs) {
      for (const text of simple) {
        await compare(query(inputs, scope, text))
      }
    }
    for (const left of ['*', '#a', '#b', '#c', ':link', ':root', ':scope', '.dev', '.optional']) {
      for (const relation of [' > ', ' ', ' ~ ', ' + ']) {
        for (const right of ['*', '.dev', '.prod', ':deduped', ':empty', ':is(#c, #a)', ':not(.workspace)']) {
          await compare(query(inputs, inputs[flags % 5], left + relation + right))
        }
      }
    }
  }
  for (const input of [false, 1, {}, [], ['#x']]) {
    const { state } = await protect(() => call('arb.queryPlan', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-query-plan', 'query-selector-all', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
