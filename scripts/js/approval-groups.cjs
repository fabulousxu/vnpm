'use strict'

// Run both original command methods on the same selected nodes. The only
// command stubs supply the CLI settings and receive the printed summary.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')

const subject = (row, base) => ({
  ...row,
  root: { path: base, realpath: base },
  isRegistryDependency: !!row.registry,
  edgesIn: new Set(row.edges || []),
  linksIn: new Set((row.links || []).map(n => subject(n, base))),
})

module.exports = async (inputs, Command, folder) => {
  const results = []
  for (const input of inputs) {
    const row = JSON.parse(input)
    const nodes = row.nodes.map(n => subject(n, row.base))
    const prefix = fs.mkdtempSync(path.join(folder, 'project-'))
    const file = path.join(prefix, 'package.json')
    fs.writeFileSync(file, JSON.stringify({ name: 'app', allowScripts: row.existing }) + '\n',
      { flag: 'wx' })
    let summary
    const cmd = {
      verb: row.action,
      logTitle: row.action + '-scripts',
      npm: { prefix, config: { get: key => {
        assert.equal(key, 'allow-scripts-pin')
        return row.pin
      } } },
      printSummary: rows => {
        assert.equal(summary, undefined)
        summary = rows.map(({ name, changes }) =>
          [name, changes.map(({ key, change }) => [key, change])])
      },
    }
    const warnings = []
    const observe = (level, title, ...messages) => {
      if (level === 'warn') {
        assert.equal(title, cmd.logTitle)
        assert.equal(messages.length, 1)
        warnings.push(messages[0])
      }
    }
    process.on('log', observe)
    try {
      const groups = Command.prototype.groupByPackage.call(cmd, nodes)
      const members = Object.entries(groups).map(([k, group]) => [k, group.length])
      const skipped = warnings.splice(0)
      await Command.prototype.writePolicyChanges.call(cmd, groups)
      const manifest = JSON.parse(fs.readFileSync(file, 'utf8'))
      assert.deepStrictEqual(Object.keys(manifest), ['name', 'allowScripts'])
      assert.equal(manifest.name, 'app')
      assert.ok(Array.isArray(summary))
      results.push([members, skipped, summary, warnings, JSON.stringify(manifest.allowScripts)])
    } finally {
      process.off('log', observe)
    }
  }
  return results
}
