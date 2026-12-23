'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const { files, write } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const apply = require('../../workspaces/arb-reify-patch.cjs')
const ref = createRequire(old.resolve('@npmcli/arborist/lib/arborist/reify.js'))
const pacote = ref('pacote')
const patch = ref('../patch.js')
const { createTwoFilesPatch } = ref('diff')
const reify = Symbol.for('reifyNode')
const diff = (name, from, to) => createTwoFilesPatch(from === null ? '/dev/null' : 'a/' + name,
  to === null ? '/dev/null' : 'b/' + name, from ?? '', to ?? '')
const record = path => files(path).map(([file, mode, count, , , bytes]) => [file, mode, count, bytes])

// Start immediately after extraction. The callback counts calls but
// never retrieves bytes. Both sides see the same project and package.
const trial = (id, mode, mask) => async (Api, trace) => {
  const root = resolve('case-' + id)
  const name = mask & 1 ? '@s/dep' : 'dep'
  const contents = Buffer.from(mode.body)
  const file = mask & 2 ? 'patches/one.patch' : 'one.patch'
  const store = !!(mask & 4)
  const folder = store ? 'node_modules/.store/box/node_modules' : 'node_modules'
  const path = resolve(root, folder, name)
  const pkg = { name, version: '1.0.0' }
  write(path, { 'package.json': JSON.stringify(pkg), x: 'old\n', extra: { y: 'blank\n' } })
  const key = resolve(root, file)
  fs.mkdirSync(resolve(key, '..'), { recursive: true })
  if (!mode.missing) {
    fs.writeFileSync(key, contents)
  }
  const registration = { path: file, integrity: mode.mismatch ? patch.patchIntegrity('different')
    : mode.noDigest ? undefined : patch.patchIntegrity(contents) }
  const node = {
    path, name, parent: { path: root }, edgesIn: new Set(), location: folder + '/' + name,
    resolved: 'file:fixture.tgz', isInStore: store, package: pkg, patched: mode.none ? null : registration,
  }
  const arb = new Api({ path: root, offline: true, ignoreScripts: true, ignorePatchFailures: !!(mask & 8) })
  arb.addTracker('reify')
  let extracted = 0
  const oldExtract = pacote.extract
  try {
    trace.push(record(root))
    if (Api === original) {
      pacote.extract = async (_spec, dest) => { assert.equal(dest, path); extracted++ }
      assert.equal(await arb[reify](node), node)
    } else {
      await apply(arb, node)
    }
  } finally {
    pacote.extract = oldExtract
    if (Api === original) {
      assert.equal(extracted, 1)
    }
    trace.push([node.patched === registration, node.patched, record(root)])
    fs.rmSync(root, { recursive: true })
  }
}

const tests = async (compare, protect) => {
  const valid = diff('x', 'old\n', 'new\n')
  const clash = diff('x', 'other\n', 'changed\n')
  const add = diff('extra/new', null, 'added\n')
  const remove = diff('extra/y', 'blank\n', null)
  let index = 0
  for (const mode of [
    { body: '', none: true }, { body: '' }, { body: valid }, { body: add }, { body: remove },
    { body: valid + add + remove }, { body: diff('x', 'old\n', '名 😀\n') },
    { body: clash, fail: true }, { body: valid + clash, fail: true },
    { body: add + add, fail: true }, { body: '--- a/x\n+++ b/x\nbad\n', fail: true },
    { body: valid, missing: true }, { body: valid, mismatch: true }, { body: valid, noDigest: true },
  ]) {
    for (let mask = 0; mask < 16; ++mask) {
      const { state } = await compare(trial(index++, mode, mask))
      assert.equal(!!state.error, !!(mode.missing || mode.mismatch || mode.noDigest ||
        (mode.fail && ((mask & 4) || !(mask & 8)))))
    }
  }
  for (const bad of [1, false, 'verify', [], ['clear', 'name'], ['verify', 'x', 'y', false, ''], {}]) {
    const { state } = await protect(() => call('arb.reifyPatch', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-patch', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
