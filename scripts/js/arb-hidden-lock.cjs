'use strict'

// workspaces/arborist/test/shrinkwrap.js "hidden lockfile only used if up
// to date", "hidden lockfile understands symlinks", and linked layouts.
const assert = require('node:assert/strict')
const { resolve, dirname } = require('node:path')
const { mkdirSync, symlinkSync, readFileSync, writeFileSync, readdirSync, utimesSync,
  lstatSync, readlinkSync } = require('node:fs')
const { run, old } = require('./arb-live.cjs')
const { paths } = require('./fixture-paths.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const validate = require('../../workspaces/arb-hidden-lock.cjs')
const { log } = require('../../workspaces/log.cjs')
const Shrink = old('@npmcli/arborist/lib/shrinkwrap.js')
const lock = 'node_modules/.package-lock.json'

const reference = async path => {
  const sw = await Shrink.load({ path, hiddenLockfile: true })
  if (sw.loadingError) {
    throw sw.loadingError
  }
  return sw.loadedFromDisk
}
const native = async path => {
  const file = resolve(path, lock)
  const { packages } = JSON.parse(readFileSync(file))
  try {
    await validate(path, file, packages)
    return true
  } catch (error) {
    log.verbose('shrinkwrap', 'failed to load ' + lock, error.message)
    throw error
  }
}

const snapshot = entries => entries.map(([name, file]) => {
  const st = lstatSync(file)
  const value = st.isSymbolicLink() ? readlinkSync(file) : st.isFile() ? readFileSync(file) : readdirSync(file)
  return [name, st.mode, st.mtimeMs, st.ino, value]
})
const tests = async (compare, protect) => {
  let count = 0
  const trial = async (packages, dirs, links = {}, newer, offset = 0, expected) => {
    const path = resolve('project-' + count++)
    for (const name of ['node_modules', ...dirs]) {
      mkdirSync(resolve(path, name), { recursive: true })
      if (name !== 'node_modules') {
        writeFileSync(resolve(path, name, 'package.json'), '{}')
      }
    }
    writeFileSync(resolve(path, lock), JSON.stringify({ lockfileVersion: 3, packages }))
    for (const [name, target] of Object.entries(links)) {
      const file = resolve(path, name)
      mkdirSync(dirname(file), { recursive: true })
      symlinkSync(target, file)
    }
    // Follow directory aliases logically, up to and including the 41st
    // link itself. Apply times via the physical parent of each alias.
    const list = () => paths(path, new Map(), new Set([resolve(path, 'missing')]))
    const entries = list()
    if (expected !== undefined) {
      assert.equal(entries.length, expected)
    }
    for (const [name, file] of entries) {
      if (!lstatSync(file).isSymbolicLink()) {
        const time = 1640000000 + (name === newer ? offset / 1000 : 0)
        utimesSync(file, time, time)
      }
    }
    const before = snapshot(entries)
    await compare(async fn => {
      try {
        return await fn(path)
      } finally {
        const after = list()
        assert.deepStrictEqual(after, entries)
        assert.deepStrictEqual(snapshot(after), before)
      }
    })
  }
  for (const dep of ['x', '@org/pkg', 'x/node_modules/y', 'x/node_modules/@org/y']) {
    const key = 'node_modules/' + dep
    const listed = { [key]: {}, ...(dep.startsWith('x/') && { 'node_modules/x': {} }) }
    for (const offset of [-1000, -1, 0, 1, 8, 9.4, 10, 10.4, 10.6, 11, 1000]) {
      for (const newer of ['node_modules', key, key + '/package.json']) {
        await trial(listed, [key], {}, newer, offset)
      }
    }
    await trial(listed, [])
    await trial({}, [key])
  }
  for (const dirs of [[], ['packages/a'], ['packages/a/node_modules/x']]) {
    for (const keys of [[], ['packages/a'], ['packages/a', 'packages/a/node_modules/x']]) {
      await trial(Object.fromEntries(keys.map(k => [k, {}])), dirs)
    }
  }
  const store = 'node_modules/.store/p@1/node_modules/p'
  await trial({ [store]: {} }, [store])
  await trial({ [store]: {} }, [])
  await trial({ '': {} }, ['node_modules/.bin', 'node_modules/.cache'])
  await trial({}, ['node_modules/@org'])
  await trial({}, [], { 'node_modules/dangling': '../missing' })
  for (const target of ['packages/a', 'packages\\a']) {
    const packages = { 'node_modules/p': { link: true, resolved: target }, 'packages/a': {} }
    for (const links of [{}, { 'node_modules/p': '../missing' }, { 'node_modules/p': '../packages/a' }]) {
      await trial(packages, ['packages/a'], links)
      await trial(packages, ['packages/a'], links, 'packages/a', 50)
    }
  }
  // Five prefix entries and three items per expansion. Direct access
  // to a permits 41 expansions. The p alias consumes one link first.
  await trial({ 'packages/a': {}, 'node_modules/p': { link: true, resolved: 'packages/a' } },
    ['packages/a/node_modules'], { 'node_modules/p': '../packages/a', 'packages/a/node_modules/self': '..' }, undefined, 0, 5 + 3 * (41 + 40))
  await trial({ 'node_modules/pkg': { link: true, resolved: 7 } }, [])
  for (const data of [null, ['visit', 'x', 0.5, 0, true], ['visit', 'x', 1, 1.2, false],
    ['extra', []], ['finish', [{}], []], ['finish', [], [false]]]) {
    const { state } = await protect(() => call('arb.hiddenLock', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-hidden-lock', 'shrinkwrap', native, tests, reference)
  .catch(error => { console.error(error); process.exitCode = 1 })
