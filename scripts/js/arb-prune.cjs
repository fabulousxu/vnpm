'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { files, graph, write } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')

const fixture = kind => {
  const root = { name: 'app', version: '1.0.0' }
  const modules = { obsolete: { 'package.json': '{"name":"obsolete","version":"1.0.0"}' } }
  const data = { node_modules: modules }
  if (kind !== 'empty') {
    const pkg = { name: 'tool', version: '1.0.1', bin: { tool: 'cli.js' } }
    modules.tool = { 'package.json': JSON.stringify(pkg), 'cli.js': '/* fixture */\n' }
    modules['.bin'] = { tool: ['../tool/cli.js'] }
    if (kind === 'workspace') {
      root.workspaces = ['packages/member']
      data.packages = { member: { 'package.json': JSON.stringify({
        name: 'member', version: '1.0.0', dependencies: { tool: '^1' },
      }) } }
      modules.member = ['../packages/member']
    } else {
      root[kind] = { tool: '^1' }
    }
  }
  data['package.json'] = JSON.stringify(root) + '\n'
  return data
}

const trial = (kind, options, index) => async (Api, effects) => {
  const path = write(resolve('project-' + index), fixture(kind))
  const before = files(path)
  effects.push(snapshot(path))
  const arb = new Api({ path, cache: resolve(path, '.cache'), offline: true, ignoreScripts: true,
    ...structuredClone(options) })
  try {
    const task = options.omit ? arb.prune({ omit: options.omit }) : arb.prune()
    assert(task instanceof Promise)
    const result = await task
    assert.equal(result, arb.actualTree)
    assert.equal(arb.idealTree, null)
    if (options.dryRun) {
      assert.deepEqual(files(path), before)
    }
    if (!options.dryRun && !options.packageLockOnly) {
      // Filtering by an ordinary root edge leaves the unselected old
      // entry untouched. A workspace-only root has no such filter nodes.
      if (options.workspacesEnabled === false && ['dependencies', 'devDependencies', 'optionalDependencies'].includes(kind)) {
        assert.equal(fs.readFileSync(resolve(path, 'node_modules/obsolete/package.json'), 'utf8'),
          '{"name":"obsolete","version":"1.0.0"}')
      } else {
        assert(!fs.existsSync(resolve(path, 'node_modules/obsolete')))
      }
      if (kind !== 'empty') {
        const dropped = (kind === 'workspace' && options.workspacesEnabled === false) ||
          (kind === 'devDependencies' && options.omit?.includes('dev')) ||
          (kind === 'optionalDependencies' && options.omit?.includes('optional'))
        assert.equal(fs.existsSync(resolve(path, 'node_modules/tool')), !dropped)
        assert(fs.statSync(resolve(path, 'node_modules/.bin')).isDirectory())
        if (dropped) {
          assert.throws(() => fs.lstatSync(resolve(path, 'node_modules/.bin/tool')), { code: 'ENOENT' })
        } else {
          assert.equal(fs.readlinkSync(resolve(path, 'node_modules/.bin/tool')), '../tool/cli.js')
        }
      }
    }
    return [graph(result, Api), arb.auditReport && arb.auditReport.toJSON()]
  } finally {
    effects.push(snapshot(path))
    if (Api === original) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async compare => {
  let index = 0
  for (const kind of ['empty', 'dependencies', 'devDependencies', 'optionalDependencies', 'workspace']) {
    for (const options of [{}, { audit: false }, { save: false }, { dryRun: true }, { packageLockOnly: true },
      { prune: false }, { workspacesEnabled: false }, { omit: ['dev'] }, { omit: ['optional'] },
      { omit: ['dev', 'optional'] }, { omit: ['dev', 'optional'], dryRun: true }]) {
      const { state } = await compare(trial(kind, options, index++))
      assert(!state.error)
    }
  }
}

run('arb-prune', 'arborist/index', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
