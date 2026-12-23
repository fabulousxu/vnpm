'use strict'

const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist/lib/index.js')

t.test('workspace sets preserve links, shared dependencies and terminal extras', t => {
  const arb = new Arborist()
  const node = () => ({ edgesOut: new Set(), edgesIn: new Set(), children: new Set() })
  const connect = (from, to, type = 'prod') => {
    const edge = { type, from, to }
    from.edgesOut.add(edge)
    to?.edgesIn.add(edge)
  }
  const root = Object.assign(node(), { realpath: '/p', isRoot: true })
  const ws = Object.assign(node(), { isWorkspace: true })
  const shared = node()
  const nested = node()
  const local = node()
  const link = Object.assign(node(), { isLink: true, target: local })
  const extra = Object.assign(node(), { extraneous: true })
  const outside = node()
  t.same(arb.workspaceNodes(root, ['w']), [])
  root.workspaces = new Map([['w', '/p/dir'], ['gone', '/p/old']])
  root.inventory = new Map([['dir', ws]])
  connect(root, ws, 'workspace')
  connect(root, shared)
  connect(root, null)
  connect(ws, link)
  connect(ws, shared)
  connect(ws, null)
  connect(shared, nested)
  connect(nested, shared)
  connect(extra, outside)
  ws.children.add(shared)
  shared.extraneous = true
  ws.children.add(extra)
  ws.children.add(local)
  const found = arb.workspaceNodes(root, ['gone', 'other', 'w', 'w'])
  t.equal(found.length, 2)
  t.equal(found[0], ws)
  t.equal(found[1], ws)
  const check = (result, expected) => {
    t.type(result, Set)
    t.equal(result.size, expected.length)
    ;[...result].forEach((value, i) => t.equal(value, expected[i]))
  }
  check(arb.workspaceDependencySet(root, ['w']), [ws, link, local, shared, nested, extra])
  check(arb.workspaceDependencySet(root, ['w'], true), [ws, shared, link, local, nested, extra])
  check(arb.excludeWorkspacesDependencySet(root), [shared, nested])
  t.end()
})
