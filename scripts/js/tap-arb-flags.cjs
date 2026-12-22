'use strict'

const t = require('tap')
const calc = require('../vnpm-adapter/workspaces/arborist/lib/calc-dep-flags.js')
const all = ['extraneous', 'dev', 'optional', 'devOptional', 'peer']
const node = (value = true) => ({
  ...Object.fromEntries(all.map(key => [key, value])),
  edgesOut: new Map(),
  unsetDepFlags () {
    for (const key of all) {
      this[key] = false
    }
  },
})
const edge = (from, to, type = {}) => from.edgesOut.set(from.edgesOut.size, { to, ...type })

t.test('the dev/optional overlap survives trimming until both are omitted', t => {
  const [root, child, leaf, owner] = [node(), node(), node(), node()]
  edge(root, child, { optional: true })
  edge(root, child, { dev: true })
  edge(root, null)
  edge(child, leaf)
  child.resolveParent = owner
  calc(root)
  for (const item of [child, leaf]) {
    t.strictSame(all.map(k => item[k]), [false, false, false, true, false])
  }
  t.equal(owner.extraneous, false)
  t.end()
})

t.test('unseen links, detached targets and self links', t => {
  const [ref, dest, leaf] = [node(false), node(false), node()]
  ref.isLink = true
  ref.target = dest
  edge(dest, leaf)
  calc(ref, false)
  t.strictSame(all.map(k => leaf[k]), Array(5).fill(false))
  dest.isLink = true
  dest.target = ref
  calc(ref, false)
  ref.target = null
  calc(ref, false)
  t.equal(ref.target, null)
  t.end()
})
