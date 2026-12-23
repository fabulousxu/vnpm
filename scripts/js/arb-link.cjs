'use strict'

// test/link.js, pending links, root precedence, target assignment and
// recalculating overrides. Identity is checked before serializing objects.
const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arborist/lib/link.js')
const node = require('../../workspaces/arborist/lib/node.js')
const original = old('@npmcli/arborist/lib/node.js')

const lifecycle = (mode, flags, op) => (Link, effects) => {
  const Node = Link === Native ? node : original
  const parent = new Node({ path: '/p', pkg: { name: 'project', dependencies: { x: '*' } } })
  const elsewhere = new Node({ path: '/outside', pkg: { name: 'other' } })
  const target = new Node({ path: '/p/lib', root: parent,
    pkg: { name: 'x', version: '1.0.0', dependencies: { y: '1' } } })
  const next = new Node({ path: '/next', pkg: { name: 'x', version: '1.1.0' } })
  const options = {
    name: 'x', path: flags & 1 ? '/p/place' : null, realpath: flags & 2 ? '/p/lib' : null,
    isStoreLink: flags & 4 ? 'store' : undefined, target: flags & 8 ? target : null,
    pkg: { name: 'alias', version: '0.1.0' },
  }
  if (mode === 1) {
    options.root = parent
  } else if (mode === 2) {
    options.parent = parent
  } else if (mode === 3) {
    options.fsParent = parent
    options.path = '/p/f'
  } else if (mode === 4) {
    options.parent = parent
    options.root = elsewhere
  }
  const link = new Link(new Proxy(options, { get (o, k) { effects.push(String(k)); return o[k] } }))
  const all = [parent, elsewhere, target, next, link, link.target]
  const ref = n => n === null ? -2 : n === undefined ? -3 : all.indexOf(n)
  const view = () => [ref(link.target), ref(link.root), ref(link.parent), ref(link.fsParent), link.path,
    link.realpath, link.resolved, link.name, link.version, link.packageName, link.isStoreLink,
    link.children === link.children, link.children.size, link.edgesOut.size, link.package === link.target?.package,
    all.map(n => n && [ref(n.root), n.location, n.linksIn.has(link), n.inventory.has(link),
      n.path, n.realpath, ref(n.resolve('x'))])]
  effects.push(['initial', view()])
  try {
    if (op === 0) {
      link.target = link.target
    } else if (op === 1) {
      link.target = null
      link.target = undefined
      link.package = { version: '7.0.0' }
    } else if (op === 2) {
      link.target = next
    } else if (op === 3) {
      link.target = null
      link.target = target
      link.parent = elsewhere
    } else {
      link.root = null
      link.parent = parent
    }
    return view()
  } finally {
    effects.push(['end', ref(link.target), link.realpath, next.linksIn.has(link)])
  }
}

const traverse = (mask, wanted) => (Link, effects) => {
  const targets = Array.from({ length: 4 }, (_, i) => ({
    edgesOut: new Map(), updateOverridesEdgeInAdded (scope) { effects.push(['applied', i, scope === rules]) },
  }))
  for (let i = 0; i < 8; i++) {
    const target = targets[(Math.floor(i / 2) + 1 + (i % 2)) % 4]
    const edge = { name: 'x' + i, get to () {
      effects.push(['to', i])
      return !(mask & (1 << i)) ? null : i % 3 ? target : { isLink: true, target }
    } }
    targets[Math.floor(i / 2)].edgesOut.set(edge.name, edge)
  }
  const rules = { getEdgeRule (edge) {
    effects.push(['rule', edge.name])
    return { name: 'x' + wanted }
  } }
  return Link.prototype.recalculateOutEdgesOverrides.call({ target: targets[0], overrides: rules })
}

const tests = async (compare, protect) => {
  for (let mode = 0; mode < 5; mode++) {
    for (let flags = 0; flags < 16; flags++) {
      for (let op = 0; op < 5; op++) {
        const result = await compare(lifecycle(mode, flags, op))
        if (!(flags & 10)) {
          assert.equal(result.state.error.message, 'must provide realpath for Link node')
        } else {
          assert.ok(result.state.value, JSON.stringify(result.state.error))
        }
      }
    }
  }
  for (let mask = 0; mask < 256; mask++) {
    for (let wanted = -1; wanted < 8; wanted++) {
      await compare(traverse(mask, wanted))
    }
  }
  for (const data of [false, '', {}, [], ['create']]) {
    const { state } = await protect(() => call('arb.link', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-link', 'link', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
