'use strict'

const assert = require('node:assert/strict')
const { resolve, dirname, join } = require('node:path')
const { writeFileSync, readFileSync, statSync, mkdirSync, mkdtempSync, existsSync,
  rmSync, linkSync, symlinkSync, unlinkSync, renameSync, chmodSync } = require('node:fs')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const candidate = require('../../workspaces/config/lib/index.js')
const tag = '@npmcli/config'
const v = dir => ({ user: resolve(dir, 'home/nested/user'), global: resolve(dir, 'prefix/etc/npmrc'),
  project: resolve(dir, 'app/.npmrc') })
const setup = (C, dir, options = {}) => {
  const cwd = resolve(dir, 'app')
  mkdirSync(cwd, { recursive: true })
  return new C({ env: { PREFIX: resolve(dir, 'prefix'), HOME: resolve(dir, 'home'), MOCK: 'fixture-value' },
    npmPath: dir, cwd, excludeNpmCwd: true, argv: [], shorthands: {}, setEnvs: false,
    definitions: { registry: { type: String, default: 'https://example.invalid/' },
      tag: { type: String }, userconfig: { type: String, default: v(dir).user },
      list: { type: [String, Array] } }, ...options })
}
const fresh = dir => {
  rmSync(dir, { recursive: true, force: true })
  mkdirSync(dir)
}
const create = (file, text) => {
  mkdirSync(dirname(file), { recursive: true })
  writeFileSync(file, text)
  chmodSync(file, 0o644)
}
const record = file => existsSync(file) ? [statSync(file).mode & 0o777, readFileSync(file)] : null
const tests = async (compare, protect, origin, contrast) => {
  const dir = mkdtempSync(resolve('cfg-save-'))
  for (const where of ['user', 'global', 'project']) {
    for (const initial of [null, '', 'tag=${MOCK}\n', 'tag=old\nlist[]=one\nlist[]=two\n', '# comment\r\n']) {
      for (const value of ['tag-value', '${MOCK}', ' hello ', ['a', 'b'], false, 1]) {
        await compare(tag, async (C, opts, effects) => {
          fresh(dir)
          const file = v(dir)[where]
          if (initial !== null) {
            create(file, initial)
          }
          const c = setup(C, dir)
          await c.load()
          const save = async () => {
            const result = c.save(where)
            assert.ok(result instanceof Promise)
            effects.push([await result, record(file), c.data.get(where).loadError])
          }
          await save()
          c.set('list', value, where)
          await save()
          await save()
          c.delete('tag', where)
          c.delete('list', where)
          await save()
          await save()
          assert.equal(existsSync(file), false)
          c.set('tag', 'reset', where)
          await save()
          assert.deepEqual(record(file), [where === 'user' ? 0o600 : 0o666, Buffer.from('tag=reset\n')])
        })
      }
    }
  }
  for (const where of ['user', undefined, 'builtin', 'cli', 'env', 'unknown', 4]) {
    await compare(tag, C => setup(C, dir).save(where))
    if (where !== 'user') {
      await compare(tag, async C => {
        const c = setup(C, dir)
        await c.load()
        return c.save(where)
      })
    }
  }
  for (const global of [true, false]) {
    const marker = global ? '(global mode enabled, ignored)' : '(same as "user" config, ignored)'
    const markerFile = resolve(marker)
    assert.ok(!existsSync(markerFile))
    const { original, native } = await contrast(tag, async (C, opts, effects) => {
      fresh(dir)
      const c = setup(C, dir, { definitions: { global: { type: Boolean, default: global },
        userconfig: { type: String, default: v(dir).project } } })
      await c.load()
      assert.equal(c.data.get('project').source, marker)
      c.set('synthetic', 'item', 'project')
      try {
        await c.save('project')
      } finally {
        effects.push(record(markerFile))
        if (existsSync(markerFile)) {
          unlinkSync(markerFile)
        }
      }
    }, [])
    assert.deepEqual(original.state.result, ['undefined', undefined])
    assert.deepEqual(original.effects, [[0o666, Buffer.from('synthetic=item\n')]])
    assert.deepEqual(native.effects, [null])
    assert.equal(native.state.error.properties[1][0][3][1], 'EUNSAFEFILE')
  }
  for (const hazard of ['replace', 'modify', 'chmod', 'symlink', 'hardlink', 'missing', 'insert', 'parent']) {
    for (const remove of [true, false]) {
      const r = await protect(tag, async C => {
        fresh(dir)
        const file = v(dir).user
        const sentinel = join(dir, 'sentinel')
        create(sentinel, 'untouched')
        if (hazard !== 'insert') {
          create(file, 'tag=old\n')
        }
        if (hazard === 'symlink' || hazard === 'hardlink') {
          unlinkSync(file)
          if (hazard === 'symlink') {
            symlinkSync(sentinel, file)
          } else {
            linkSync(sentinel, file)
          }
        }
        const c = setup(C, dir)
        await c.load()
        if (hazard === 'modify') {
          writeFileSync(file, 'tag=changed\n')
        } else if (hazard === 'chmod') {
          chmodSync(file, 0o600)
        } else if (hazard === 'replace') {
          renameSync(file, file + '.old')
          create(file, 'tag=old\n')
        } else if (hazard === 'insert') {
          create(file, 'tag=inserted\n')
        } else if (hazard === 'missing') {
          unlinkSync(file)
        } else if (hazard === 'parent') {
          renameSync(dirname(file), dirname(file) + '.backup')
          symlinkSync(dirname(file) + '.backup', dirname(file))
        }
        const snapshot = record(file)
        for (const key of Object.keys(c.data.get('user').raw)) {
          c.delete(key, 'user')
        }
        if (!remove) {
          c.set('tag', 'not written', 'user')
        }
        try {
          await c.save('user')
        } finally {
          assert.deepEqual(record(file), snapshot)
          assert.deepEqual(record(sentinel), [0o644, Buffer.from('untouched')])
        }
      })
      assert.ok(r.state.error)
      assert.equal(r.state.error.properties[1].find(([name]) => name === 'code')[3][1],
        hazard === 'parent' ? 'ENOTDIR' : ['symlink', 'hardlink'].includes(hazard) ? 'EUNSAFEFILE' : 'ESTALE')
    }
  }
  for (const arg of [[], ['x', null, false, true], [null, {}, false, true], [null, null, 0, 0]]) {
    const r = await protect(tag, () => call('config.save', arg))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-save.jsonl', { [tag]: candidate }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
