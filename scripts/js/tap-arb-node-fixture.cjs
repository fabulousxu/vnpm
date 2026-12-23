'use strict'

const t = require('tap')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')
const original = require('./fixtures/utils.js')
const mirrored = require('../vnpm-adapter/workspaces/arborist/test/fixtures/utils.js')

t.test('the mirrored tree printer preserves maps, sets and nested node paths', t => {
  const input = () => new Map([['C:\\top', new Set(['D:\\child', { path: 'E:\\inner' }])]])
  const names = mirrored.normalizePaths(input())
  t.strictSame(names, new Map([['C:\\top', new Set(['/child', { path: '/inner' }])]]))
  t.strictSame(names, original.normalizePaths(input()))
  const normalizedKeys = () => new Map([...input()].map(([key, value]) => [original.normalizePath(key), value]))
  const output = mirrored.normalizePaths(normalizedKeys())
  t.strictSame(output, new Map([['/top', new Set(['/child', { path: '/inner' }])]]))
  t.strictSame(output, original.normalizePaths(normalizedKeys()))
  const root = new Node({ path: '/p', pkg: { name: 'sample-root', dependencies: { x: '*' } } })
  new Node({ parent: root, name: 'x', pkg: { name: 'x', version: '1.0.0' } })
  t.strictSame(mirrored.printTree(root), original.printTree(root))
  t.end()
})
