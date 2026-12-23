'use strict'

// test/shrinkwrap.js, saving dependency-free shrinkwrap object, and every
// package-lock fixture used by the native lockfile save checks.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, join } = require('node:path')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arborist/lib/shrinkwrap.js')

const path = resolve('sample')
const snapshot = () => fs.readdirSync(path, { recursive: true }).sort().map(name => {
  const file = join(path, name)
  const info = fs.lstatSync(file)
  return [name, info.mode, info.nlink, info.isSymbolicLink() ? fs.readlinkSync(file)
    : info.isFile() ? fs.readFileSync(file, 'base64') : null]
})
const isolated = (seed, action) => async (C, effects) => {
  fs.mkdirSync(path)
  try {
    if (seed) {
      fs.cpSync(seed, path, { recursive: true, verbatimSymlinks: true })
    }
    effects.push(snapshot())
    return await action(C, effects)
  } finally {
    effects.push(snapshot())
    fs.rmSync(path, { recursive: true })
  }
}

const tests = async (compare, protect) => {
  for (const input of JSON.parse(fs.readFileSync('fixture.json'))) {
    const { version, hidden, format } = input
    await compare(isolated(input.path, async (C, effects) => {
      const s = await C.load({ path, hiddenLockfile: hidden, lockfileVersion: version })
      const first = s.save({ format })
      assert.ok(first instanceof Promise)
      effects.push(await first, s.lockfileVersion, snapshot())
      return [await s.save({ format }), s.originalLockfileVersion, s.lockfileVersion, s.filename, s.data]
    }))
  }
  await compare(C => new C().save())
  for (const hiddenLockfile of [true, false]) {
    await compare(isolated(null, async C => {
      const s = await C.load({ path, hiddenLockfile })
      s.filename = join(path, 'absent', 'target')
      return s.save()
    }))
  }
  for (const data of ['', '# no entries\n', 'x@1:\n  version "1.0.0"\n']) {
    await compare(isolated(null, async C => {
      fs.writeFileSync(join(path, 'yarn.lock'), data, { mode: 0o640 })
      const s = await C.load({ path })
      return [await s.save(), await s.save()]
    }))
  }
  for (const kind of ['directory', 'link', 'hardlink', 'parent']) {
    const { effects, state } = await protect(isolated(null, async (C, effects) => {
      const s = await C.reset({ path, hiddenLockfile: kind !== 'link' })
      const dir = join(path, 'node_modules')
      const keep = join(path, 'sentinel')
      fs.writeFileSync(keep, 'unchanged')
      if (kind === 'parent') {
        fs.symlinkSync('.', dir)
      } else {
        fs.mkdirSync(dir)
        if (kind === 'directory') {
          fs.mkdirSync(s.filename)
          fs.writeFileSync(join(s.filename, 'sentinel'), 'unchanged')
        } else if (kind === 'link') {
          fs.symlinkSync(keep, s.filename)
        } else {
          fs.linkSync(keep, s.filename)
        }
      }
      effects.push(snapshot())
      return s.save()
    }))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFEFILE')
    assert.deepEqual(effects[2], effects[1])
  }
  for (const data of [false, [], ['target', true], ['target', [false]], ['directory', 2]]) {
    const { state } = await protect(() => call('arb.lockSave', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-lock-save', 'shrinkwrap', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
