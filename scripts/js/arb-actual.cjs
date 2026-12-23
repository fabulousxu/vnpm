'use strict'

const assert = require('node:assert/strict')
const { join, resolve } = require('node:path')
const { utimesSync } = require('node:fs')
const { old, run } = require('./arb-live.cjs')
const { files, graph, write } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist/lib/index.js')
const original = old('@npmcli/arborist')
const json = JSON.stringify

const runTree = (base, options, args = {}) => async (Api, effects) => {
  const before = files(base)
  const path = join(base, 'project')
  const arb = new Api({ path, ...options })
  const sink = join(base, 'new-root')
  const root = args.root ? new Api.Node({
    path: sink, pkg: { name: 'new', dependencies: { x: '*' } }, dev: true, devOptional: true,
    meta: await Api.Shrinkwrap.reset({ path: sink }),
  }) : undefined
  const opts = { ...args, root, filter (node, name) {
    effects.push(['filter', this === arb, node.path, name])
    if (name === args.reject) {
      throw new RangeError('filter ' + name)
    }
    return name !== args.skip
  }, transplantFilter (node) {
    effects.push(['transplant', this === arb, node.path, node.name])
    if (node.name === args.fail) {
      throw new RangeError('transplant ' + node.name)
    }
    return node.name !== args.remove
  } }
  try {
    const first = arb.loadActual(opts)
    assert(first instanceof Promise)
    assert.equal(arb.actualTree, undefined)
    const other = arb.loadActual({ get root () { throw new Error('in-flight options re-read') } })
    const [tree, reused] = await Promise.all([first, other])
    assert.equal(tree, reused)
    assert.equal(tree, arb.actualTree)
    assert.equal(await arb.loadActual(), tree)
    assert.equal(arb.virtualTree, undefined)
    if (root) {
      assert.equal(tree, root)
    }
    return [graph(tree, Api), Array.from(tree.inventory.values(), n => [n.path, n.isInStore])]
  } catch (error) {
    await assert.rejects(arb.loadActual(), e => e === error)
    throw error
  } finally {
    effects.push(['published', !!arb.actualTree])
    assert.deepStrictEqual(files(base), before)
  }
}

const tests = async (compare, protect) => {
  let next = 0
  const make = (project, extras) => write(resolve('tree-' + ++next), { project, ...extras })
  const folder = (pkg, sub = {}) => ({ 'package.json': json(pkg), ...sub })
  const basePkg = { name: 'project', version: '1.0.0', dependencies: { x: '*' } }
  const child = { name: 'x', version: '1.0.0', dependencies: { y: '^1' } }
  const leaf = folder({ name: 'y', version: '1.2.3' })
  const chain = folder(child, { node_modules: { y: leaf } })
  const root = folder(basePkg, { node_modules: { x: chain, '.hidden': {}, '.retired': {} } })
  const base = make(root)
  for (let mask = 0; mask < 64; mask++) {
    const args = { forceActual: !!(mask & 1), ignoreMissing: !!(mask & 2),
      root: !!(mask & 4), skip: mask & 8 ? 'y' : undefined, remove: mask & 16 ? 'x' : undefined }
    const result = await compare(runTree(base, { global: !!(mask & 32) }, args))
    assert(result.state.value)
  }
  for (const tree of [{}, { 'package.json': '{' }, { 'package.json': 'null' }, { 'package.json': {} },
    { node_modules: { x: {} } }, { node_modules: { x: ['../unknown'] } },
    { node_modules: { '@oops': 'file' } }, { node_modules: { '@s': { x: chain, '.ignored': {} } } },
    folder({ name: 'p', devDependencies: { x: '*' } }, { node_modules: { x: { 'package.json': 'bad' } } }),
    folder({ ...basePkg, overrides: { x: '2' } }), folder({ ...basePkg, workspaces: 'bad' })]) {
    const dir = make(tree)
    for (const options of [{}, { global: true }, { ignoreMissing: true }, { forceActual: true }]) {
      await compare(runTree(dir, options))
    }
  }
  for (const link of ['../local', '../../library', '../node_modules/.store/x/node_modules/x']) {
    const x = folder({ ...child, optionalDependencies: { y: '1' } })
    const dir = make(folder(basePkg, { local: x, node_modules: {
      x: [link], '.store': { x: { node_modules: { x, y: leaf } } },
    } }), { library: x, node_modules: { y: leaf } })
    for (const options of [{}, { global: true }, { ignoreMissing: true }, { installStrategy: 'linked' }]) {
      const result = await compare(runTree(dir, options))
      assert(result.state.value)
    }
  }
  for (const entry of [undefined, 'dependencies', 'devDependencies', 'optionalDependencies', 'peerDependencies']) {
    const p = { name: 'p', workspaces: ['packages/*'], ...(entry && { [entry]: { x: '*' } }) }
    for (const linked of [true, false]) {
      const dir = make(folder(p, { packages: { x: chain },
        ...(linked && { node_modules: { x: ['../packages/x'] } }) }))
      for (const options of [{}, { installStrategy: 'linked' }]) {
        const result = await compare(runTree(dir, options))
        assert(result.state.value)
      }
    }
  }
  for (const args of [{ reject: 'x' }, { reject: 'y' }, { root: true, fail: 'x' }]) {
    const result = await compare(runTree(base, {}, args))
    if (args.fail) {
      assert.equal(result.state.error.message, 'transplant x')
    } else {
      assert(result.state.value)
    }
  }
  const extension = 'exports.transformManifest = () => ({ dependencies: { injected: "^1" } })'
  for (const rule of [
    { optionalDependencies: { z: '*' } },
    { dependencies: { injected: '2' } },
    { peerDependencies: { y: '3' }, peerDependenciesMeta: { y: { optional: true } } },
  ]) {
    const dir = make(folder({ ...basePkg, packageExtensions: { x: rule } }, {
      '.npm-extension.cjs': extension, node_modules: { x: folder(child) },
    }))
    for (const ignoreExtension of [false, true]) {
      const result = await compare(runTree(dir, { ignoreExtension }))
      if (!ignoreExtension && rule.dependencies) {
        assert.equal(result.state.error.properties[1].find(row => row[0] === 'code')[3][1], 'EEXTENSIONDUPDEP')
      } else {
        assert(result.state.value)
      }
    }
  }
  for (const project of [['library'], ['../missing']]) {
    const dir = make(project, { library: root })
    for (const global of [false, true]) {
      const result = await compare(runTree(dir, { global }))
      if (project[0] === '../missing') {
        assert.equal(result.state.error.properties[1].find(row => row[0] === 'code')[3][1], 'ENOENT')
      } else {
        assert(result.state.value)
      }
    }
  }
  const cache = make(folder(basePkg, { node_modules: {
    'x': folder(child),
    '.package-lock.json': json({ lockfileVersion: 3, packages: {
      'node_modules/x': { version: '1.5.0', optional: true },
    } }),
  } }))
  const file = join(cache, 'project/node_modules/.package-lock.json')
  utimesSync(file, 2000000000, 2000000000)
  for (const forceActual of [false, true]) {
    const result = await compare(runTree(cache, { forceActual }))
    assert(result.state.value)
    assert.equal(result.effects.some(row => row[0] === 'filter'), forceActual)
  }
  for (const input of [[], {}, false, 'x', ['steps'], ['steps', true, true, true],
    ['steps', true, false, true], ['steps', true, 0, false], ['steps', true, false, 1]]) {
    const { state } = await protect(() => call('arb.actual', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-actual', 'actual', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
