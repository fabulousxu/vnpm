'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, relative } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { files, write } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const { validate, link } = require('../../workspaces/arb-reify-link.cjs')
const sparse = require('../../workspaces/arb-reify-sparse.cjs')
const retire = require('../../workspaces/arb-reify-retire.cjs')
const nodeStep = Symbol.for('reifyNode')
const cleanup = Symbol.for('rollbackCreateSparseTree')
const reverse = Symbol.for('rollbackRetireShallowNodes')
const trash = Symbol.for('trashList')
const record = path => files(path).map(([file, mode, count, , , bytes]) => [file, mode, count, bytes])

const trial = (id, mask, mode) => async (Api, trace) => {
  const root = resolve('case-' + id)
  const name = mask & 1 ? '@org/item' : 'item'
  const owner = mask & 2 ? resolve(root, 'member') : root
  const nm = resolve(owner, 'node_modules')
  const path = resolve(nm, name)
  write(root, { actual: { marker: 'keep' }, other: { marker: 'other' }, member: {} })
  if (mode.nonDir) {
    if (mode.regular) {
      fs.writeFileSync(nm, 'not a directory')
    } else {
      fs.symlinkSync(relative(owner, resolve(root, 'other')), nm)
    }
  } else if (mask & 4) {
    fs.mkdirSync(path, { recursive: true })
    fs.writeFileSync(resolve(path, 'old'), 'prior')
  } else if (mask & 8) {
    fs.mkdirSync(resolve(path, '..'), { recursive: true })
    fs.symlinkSync('prior', path)
  }
  const target = { path: root, package: {} }
  if (mode.override) {
    target.package.overrides = { [name]: mode.override }
  }
  const node = {
    parent: { path: owner }, root: mode.noRoot ? null : { target }, package: {}, isLink: true,
    realpath: resolve(root, 'actual'), path, name, location: relative(root, path),
    resolved: mode.spec, isUndeclaredWorkspaceLink: mode.hidden,
    edgesIn: [{ from: { isRoot: false }, overrides: {} }, { from: { isRoot: true }, overrides: mode.edge }],
  }
  const strict = !!(mask & 16)
  const arb = new Api({
    path: root, offline: true, strictAllowScripts: strict, ignoreScripts: !!(mask & 32),
    dangerouslyAllowAllScripts: mode.all, audit: false,
  })
  const state = {
    validated: new Set(), createdLinks: new Set(), retiredPaths: {}, sparseRoots: new Set(),
  }
  arb.addTracker('reify')
  const error = Object.assign(new Error('halt'), { code: strict ? 'ESTRICTALLOWSCRIPTS' : 'OTHER' })
  try {
    trace.push(['before', record(root)])
    const apply = async () => {
      if (Api === original) {
        assert.equal(await arb[nodeStep](node), node)
      } else {
        await validate(arb, state, nm)
        await link(arb, state, node)
      }
      trace.push([record(root), [...arb[trash]]])
    }
    await apply()
    if (mode.again) {
      await apply()
    }
    if (Api === original) {
      assert.equal(await arb[cleanup](error).catch(e => e), error)
    } else {
      arb[reverse] = (cause, failures) => retire.rollback(arb, state, cause, failures)
      assert.equal(await sparse.rollback(arb, state, error).catch(e => e), error)
    }
    return record(root)
  } finally {
    fs.rmSync(root, { recursive: true })
  }
}

const tests = async (compare, protect) => {
  const spec = 'file:../recorded/./pkg'
  let index = 0
  for (const mode of [
    {}, { hidden: true }, { spec }, { spec, override: 'file:./other' },
    { spec, override: { '.': 'file:other' } }, { spec, edge: {}, noRoot: true }, { spec, edge: {}, again: true },
    { spec: 'no-file', override: 'file:other', all: true }, { nonDir: true }, { nonDir: true, regular: true },
  ]) {
    for (let mask = 0; mask < 64; ++mask) {
      const { state } = await compare(trial(index++, mask, mode))
      assert(!state.error)
    }
  }
  for (const bad of ['node_modules', 'node_modules/@s', 'node_modules/@s/pkg/extra',
    'node_modules/.cache', 'node_modules/.git/config', 'other/path', 'node_modules/a/node_modules']) {
    const { state } = await protect(() => call('arb.reifyLink', ['slot', bad]))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFEPATH')
  }
  for (const bad of [1, false, ['slot'], ['modules', null], ['override', 'x'], {}]) {
    const { state } = await protect(() => call('arb.reifyLink', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-link', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
