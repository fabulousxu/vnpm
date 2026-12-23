'use strict'

// Only self-contained fixtures, with literal commands that write under
// the package path. No replacement loader, policy checker or bin linker.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { shape } = require('./api-live.cjs')
const { files, graph, write } = require('./arb-tree.cjs')
const current = require('../../workspaces/arborist')
const original = old('@npmcli/arborist')
const trash = Symbol.for('trashList')
const command = 'printf "[%s]" "$npm_lifecycle_event" >> events'
const json = JSON.stringify
const fixture = (base, mode) => {
  const { link, optional, fail, withBin, scripts } = mode
  const deps = optional ? 'optionalDependencies' : 'dependencies'
  const project = { name: 'project', version: '1.0.0', [deps]: { sample: '1' } }
  if (link) {
    project.workspaces = ['packages/sample']
  }
  const pkg = { name: 'sample', version: '1.1.0', gypfile: false }
  if (scripts) {
    pkg.scripts = { preinstall: command, prepare: command,
      install: fail ? command + ' && exit 12' : command, postinstall: command }
  }
  if (withBin) {
    pkg.bin = { sample: 'cli' }
  }
  const data = { 'package.json': json(pkg), cli: '#!/bin/sh\r\nprintf "cli\\n"\r\n' }
  return write(base, {
    'package.json': json(project),
    node_modules: { sample: link ? ['../packages/sample'] : data },
    ...(link ? { packages: { sample: data } } : {}),
  })
}

// Independent input trees get different inodes and modification times.
// Compare path, type, permissions, link count, link text and file bytes.
const snapshot = dir => files(dir).map(([path, mode, links, , , value]) => [path, mode, links, value])
const trial = (path, mode, options) => async (Api, effects) => {
  fixture(path, mode)
  effects.push(snapshot(path))
  const arb = new Api({ path, offline: true, ignoreExtension: true, ...structuredClone(options) })
  const listeners = ['time', 'progress', 'input'].map(key => {
    const listener = (...values) => effects.push([key, ...values])
    process.on(key, listener)
    return () => process.off(key, listener)
  })
  try {
    const input = {}
    if (mode.explicit) {
      const tree = await arb.loadActual()
      const item = tree.children.get('sample')
      assert(item)
      input.nodes = [item, item.target, item]
    }
    if (mode.handle) {
      input.handleOptionalFailure = true
    }
    const task = mode.defaults ? arb.rebuild() : arb.rebuild(input)
    assert(task instanceof Promise)
    assert.equal(await task, undefined)
    if (mode.repeat) {
      const tree = arb.actualTree
      effects.push(['repeat', arb.scriptsRun.size])
      await arb.rebuild({ nodes: [] })
      assert.equal(arb.actualTree, tree)
    }
  } finally {
    listeners.forEach(remove => remove())
    const records = [...arb.scriptsRun]
    for (const result of records) {
      assert([...arb.actualTree.inventory.values()].some(node => node.package === result.pkg))
    }
    effects.push(arb.actualTree && graph(arb.actualTree, Api), [...arb[trash]], shape(records),
      records.map(item => item.event), snapshot(path))
    if (Api === original) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async compare => {
  let id = 0
  let errors = 0
  let links = 0
  for (const link of [false, true]) {
    for (const scripts of [false, true]) {
      for (const withBin of [true, false]) {
        const mode = { link, withBin, scripts }
        for (const options of [
          {}, { ignoreScripts: true }, { binLinks: false }, { ignoreScripts: true, binLinks: false },
          { allowScripts: { sample: true } }, { allowScripts: { sample: false } }, { strictAllowScripts: true },
          { foregroundScripts: true, allowScripts: { sample: true } },
          { workspacesEnabled: false }, { workspaces: ['sample'] }, { workspaces: ['other'] },
          { workspaces: ['sample'], includeWorkspaceRoot: true },
        ]) {
          for (const explicit of [true, false]) {
            const { state, effects } = await compare(trial(resolve('project-' + id++),
              { ...mode, explicit, defaults: !explicit }, options))
            if (state.error) {
              ++errors
            }
            if (effects.at(-1).some(([file]) => file.endsWith('/.bin/sample'))) {
              ++links
            }
            if (link && scripts && !Object.keys(options).length) {
              assert.deepEqual(effects.at(-2), ['preinstall', 'prepare', 'install', 'postinstall'])
            }
          }
        }
      }
    }
    for (const optional of [false, true]) {
      for (const fail of [false, true]) {
        for (const handle of [false, true]) {
          for (const explicit of [false, true]) {
            const mode = { link, scripts: true, withBin: true, explicit, fail, optional, handle, repeat: !fail }
            const { state, effects } = await compare(trial(resolve('project-' + id++), mode,
              { allowScripts: { sample: true } }))
            if (!link) {
              assert.equal(!!state.error, fail && !(optional && handle))
              assert.equal(effects.at(-2).length, fail ? 1 : 6)
            }
          }
        }
      }
    }
  }
  assert(errors && links)
}

run('arb-rebuild-entry', 'arborist/rebuild', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
