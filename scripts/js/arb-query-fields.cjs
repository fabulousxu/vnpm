'use strict'

// workspaces/arborist/test/query-selector-all.js. The JS API accepts live
// nodes. Access order and iterator cleanup are observable to the caller.
const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const query = require('../../workspaces/arborist/lib/query-selector-all.js')

const probe = (text, value, fail) => async (select, effects) => {
  const read = (key, result) => {
    effects.push(key)
    if (key === fail) {
      throw new RangeError(key)
    }
    return result
  }
  const edges = {
    * [Symbol.iterator] () {
      try {
        yield { get invalid () { return read('first.invalid', value) } }
        yield { get invalid () { return read('next.invalid', !value) } }
      } finally {
        effects.push('close')
      }
    },
  }
  const item = {
    get dev () { return read('dev', value) },
    get inBundle () { return read('inBundle', value) },
    get isWorkspace () { return read('isWorkspace', value) },
    get edgesOut () { return read('edgesOut', { get size () { return read('out.size', value) } }) },
    get edgesIn () { return read('edgesIn', edges) },
    get extraneous () { return read('extraneous', value) },
    get overridden () { return read('overridden', value) },
    get package () { return read('package', { get private () { return read('private', value) } }) },
    get target () {
      return read('target', { get edgesIn () {
        return read('in', { get size () { return read('in.size', value) } })
      } })
    },
  }
  const scope = { root: { inventory: new Set([item]) } }
  const nodes = await select(scope, text)
  assert.ok(nodes.every(n => n === item))
  return nodes.length
}

const nested = text => async (select, effects) => {
  class Sample {
    constructor ({ pkg }) {
      effects.push(['constructor', pkg])
      this.pkg = pkg
    }
  }
  const root = Object.create(Sample.prototype)
  root.root = root
  const edge = { name: 'absent', missing: true, spec: '^1', from: root, to: null }
  root.edgesOut = new Map([['absent', edge]])
  root.inventory = new Set([root])
  const result = await select(root, text)
  return result.map(n => n === root ? 'root' : n === null ? null : [
    n.constructor.name, Object.keys(n), n.pkg, n.queryContext, n.type, n.spaces, n.nodes,
    n.length, String(n), n.edgesIn.size, n.edgesIn.has(edge), result.indexOf(n),
  ])
}

const tests = async compare => {
  const selectors = ['.prod', '.workspace', '.bundled', ':empty', ':extraneous', ':overridden',
    ':private', ':invalid', ':deduped', ':empty:private', '.prod:deduped', ':invalid:overridden',
    ':private:is(:deduped, .prod)', ':has(:scope:empty)', ':not(.prod, :invalid)']
  for (const value of [undefined, null, false, true, 0, 1, 2, '', '0', '2', [], {}]) {
    for (const text of selectors) {
      await compare(probe(text, value))
    }
  }
  for (const fail of ['dev', 'isWorkspace', 'inBundle', 'edgesOut', 'out.size', 'extraneous',
    'overridden', 'package', 'private', 'edgesIn', 'first.invalid', 'next.invalid', 'target', 'in', 'in.size']) {
    for (const value of [true, false]) {
      await compare(probe(selectors.slice(0, 9).join(', '), value, fail))
    }
  }
  for (const text of [':missing', ':missing, :missing', ':not(:missing)', ':is(:missing)', ':is(:missing, :missing)',
    ':is(:missing).prod', ':is(:missing):invalid', ':is(:missing):empty', ':is(:missing):deduped',
    ':is(:missing):private', ':is(:missing):has(:scope)', ':is(:missing):has(:missing)',
    ':is(:missing):type(registry)', ':is(:missing):type(registry):empty', ':missing, :is(:missing)']) {
    await compare(nested(text))
  }
}
run('arb-query-fields', 'query-selector-all', query, tests)
