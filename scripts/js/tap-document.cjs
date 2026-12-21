'use strict'

const t = require('tap')
const fs = require('node:fs')
const { join } = require('node:path')
const path = '../vnpm-adapter/workspaces/document.cjs'
const { read, write } = require(path)

t.test('format symbols and original syntax errors', async t => {
  const dir = t.testdir({ x: '{', y: '42', z: '{"version":"1"}', folder: {} })
  const bad = join(dir, 'x')
  await t.rejects(read(bad), { code: 'EJSONPARSE', position: 1, systemError: SyntaxError })
  await read(bad).then(() => t.fail('read an incomplete document'), err => {
    err.name = 'ignored'
    t.equal(err.name, 'JSONParseError')
    t.equal(Object.prototype.toString.call(err), '[object JSONParseError]')
  })
  t.equal(await read(join(dir, 'y')), 42)
  await t.rejects(read(join(dir, 'folder')), { code: 'EISDIR' })
  const z = join(dir, 'z')
  const pkg = await read(z)
  await write(z, pkg)
  t.equal(fs.readFileSync(z, 'utf8'), '{"version":"1"}')
  fs.writeFileSync(z, 'other bytes')
  await t.rejects(write(z, pkg), { code: 'ESTALE' })
  const linked = join(dir, 'link')
  fs.linkSync(z, linked)
  await t.rejects(write(linked, {}), { code: 'EUNSAFEFILE' })
  await t.rejects(write(join(z, 'nested'), {}), { code: 'ENOTDIR' })
  await write(join(dir, 'literal'), 1)
  t.equal(fs.readFileSync(join(dir, 'literal'), 'utf8'), '1\n')
})

t.test('descriptor races and non-regular files', async t => {
  const dir = t.testdir({ file: '{"ok":true}' })
  const file = join(dir, 'file')
  const { open } = fs.promises
  const id = require.resolve(path)
  const saved = require.cache[id]
  delete require.cache[id]
  let race
  fs.promises.open = async (...args) => {
    const handle = await open(...args)
    if (race === 'after-read') {
      const load = handle.readFile.bind(handle)
      handle.readFile = async () => {
        const bytes = await load()
        fs.appendFileSync(file, ' ')
        return bytes
      }
    } else if (race === 'replaced') {
      fs.renameSync(file, file + '.old')
      fs.writeFileSync(file, 'new')
    } else if (race === 'hardlinked') {
      fs.linkSync(file, file + '.link')
    }
    return handle
  }
  const doc = require(path)
  fs.promises.open = open
  require.cache[id] = saved
  const pipe = join(dir, 'fifo')
  require('node:child_process').execFileSync('mkfifo', [pipe])
  await t.rejects(doc.read(pipe), { code: 'EUNSAFEFILE' })
  race = 'after-read'
  await t.rejects(doc.read(file), { code: 'ESTALE' })
  race = 'replaced'
  await t.rejects(doc.write(file, {}), { code: 'ESTALE' })
  t.equal(fs.readFileSync(file, 'utf8'), 'new')
  fs.unlinkSync(file)
  race = 'hardlinked'
  await t.rejects(doc.write(file, {}), { code: 'ESTALE' })
  t.equal(fs.readFileSync(file, 'utf8'), '')
})
