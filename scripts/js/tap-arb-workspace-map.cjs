'use strict'

const t = require('tap')
const { join } = require('node:path')
const { virtual } = require('../vnpm-adapter/workspaces/arb-workspace-map.cjs')

t.test('lockfile membership order, duplicate names and omitted entries', t => {
  const options = { lockfile: { packages: {
    '': { workspaces: { packages: ['shared/*', 'pkg/**', '!pkg/b', 'pkg/b', '!pkg/c'] } },
    'pkg/a': { name: 'same' }, 'pkg/b': {}, 'pkg/node_modules/dep': {}, 'pkg/c': {},
    'pkg/@org/x': {}, 'shared/a': {}, 'shared/b': { name: 'same' },
  } } }
  t.same([...virtual(options)], [['a', join(process.cwd(), 'shared/a')], ['same', join(process.cwd(), 'pkg/a')],
    ['b', join(process.cwd(), 'pkg/b')], ['@org/x', join(process.cwd(), 'pkg/@org/x')]])
  t.equal(options.cwd, process.cwd())
  t.same([...virtual({ cwd: '/p', lockfile: {} })], [])
  t.same([...virtual({ lockfile: { packages: { '': { workspaces: [] } } } })], [])
  t.throws(() => virtual(), { code: 'EMAPWORKSPACESLOCKFILE' })
  t.throws(() => virtual({ lockfile: { packages: { '': { workspaces: 'bad' } } } }), { code: 'EWORKSPACESCONFIG' })
  t.throws(() => virtual({ lockfile: { packages: { '': { workspaces: [false] } } } }), /pattern.match/)
  t.end()
})
