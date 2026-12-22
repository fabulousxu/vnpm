'use strict'

const t = require('tap')
const fs = require('node:fs')
const path = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const storage = require('../vnpm-adapter/workspaces/config-save.cjs')
const fixture = (file, raw = { value: 'new' }) => {
  const layer = { source: file, raw }
  return { loaded: true, data: new Map([['user', layer]]) }
}
const observe = (api, c, text, error) => {
  const layer = c.data.get('user')
  api.remember(layer, layer.source, text, error)
}
const read = file => fs.readFileSync(file, 'utf8')

t.test('only loaded file identities are writable', async t => {
  const dir = t.testdir({ file: 'original', backup: { rc: 'private' } })
  const missing = path.join(dir, 'missing/rc')
  const c = fixture(missing)
  observe(storage, c, 'invalid')
  await t.rejects(storage.save(c, 'user'), { code: 'EUNSAFEFILE' })
  observe(storage, c, null, { code: 'EACCES' })
  await t.rejects(storage.save(c, 'user'), { code: 'EUNSAFEFILE' })
  const empty = fixture(missing, {})
  observe(storage, empty, null, { code: 'ENOENT' })
  await storage.save(empty, 'user')
  t.notOk(fs.existsSync(path.dirname(missing)))
  observe(storage, c, null, { code: 'ENOENT' })
  await storage.save(c, 'user')
  t.equal(fs.statSync(missing).mode & 0o777, 0o600)
  t.equal(read(missing), 'value=new\n')
  await storage.save(c, 'user')
  fs.linkSync(missing, path.join(dir, 'alias'))
  await t.rejects(storage.save(c, 'user'), { code: 'EUNSAFEFILE' })
  fs.symlinkSync('backup', path.join(dir, 'link'))
  const linked = fixture(path.join(dir, 'link/rc'))
  observe(storage, linked, 'private')
  await t.rejects(storage.save(linked, 'user'), { code: 'ENOTDIR' })
  t.equal(read(path.join(dir, 'backup/rc')), 'private')
  const property = Object.getOwnPropertyDescriptor(process, 'platform')
  Object.defineProperty(process, 'platform', { configurable: true, value: 'other' })
  try {
    await t.rejects(storage.save(c, 'user'), { code: 'ENOTSUP' })
  } finally {
    Object.defineProperty(process, 'platform', property)
  }
})

t.test('short reads, swaps and post-write changes are reported', async t => {
  const dir = t.testdir({ file: 'value=old\n' })
  const file = path.join(dir, 'file')
  const c = fixture(file)
  const lstat = fs.lstatSync
  const stat = fs.fstatSync
  for (const when of ['read', 'parent', 'target', 'saved']) {
    let count = 0
    const changed = info => new Proxy(info, {
      get (obj, key) { return key === 'ino' ? obj.ino + 1n : obj[key] },
    })
    const api = inject('config-save.cjs', {
      'node:fs': {
        readSync: when === 'read' ? () => 0 : fs.readSync,
        lstatSync: (name, opts) => {
          const info = lstat(name, opts)
          return when === 'parent' && name === dir ? changed(info) : info
        },
        fstatSync: (fd, opts) => {
          const info = stat(fd, opts)
          count++
          return (when === 'target' && count === 2) || (when === 'saved' && count === 3)
            ? changed(info) : info
        },
      },
    })
    observe(api, c, 'value=old\n')
    await t.rejects(api.save(c, 'user'), { code: 'ESTALE' })
    t.equal(read(file), when === 'saved' ? 'value=new\n' : 'value=old\n')
  }
})

t.test('workspace discovery error reconstruction', async t => {
  const dir = t.testdir({ broken: '{', empty: 'null', valid: '{}' })
  const fake = { data: new Map([['cli', { data: {} }]]), cwd: dir, npmPath: dir }
  const discover = status => inject('config-project.cjs', {
    'bridge.cjs': { call: async () => [dir, null, status] },
  }).local(fake)
  await t.rejects(discover(['manifest', path.join(dir, 'broken')]),
    { code: 'EJSONPARSE', message: /^Invalid package.json:/ })
  await t.rejects(discover(['manifest', path.join(dir, 'empty')]), /Can not normalize/)
  await t.rejects(discover(['manifest', path.join(dir, 'valid')]), { code: 'ESTALE' })
  await t.rejects(discover(['failure', { name: 'Error', code: 'EDUP', message: 'duplicate', details: {} }]),
    { code: 'EDUP' })
})
