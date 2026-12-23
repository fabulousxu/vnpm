'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { join, dirname, resolve, sep } = require('node:path')

// Fixture symlinks are direct. Enumerate every logical path, even in a
// directory cycle. Resolve each component at its physical parent so that
// reading an entry does not have to traverse the entire chain again.
const sandbox = fs.realpathSync.native(process.cwd()) + sep
const paths = (root, nested = new Map(), missing = new Set()) => {
  const result = []
  const visit = (dir, physical, links) => {
    for (const name of fs.readdirSync(physical)) {
      const item = join(dir, name)
      const full = join(physical, name)
      const stat = fs.lstatSync(full)
      result.push([item, full])
      if (stat.isDirectory()) {
        visit(item, full, links)
      } else if (stat.isSymbolicLink()) {
        const target = resolve(dirname(full), fs.readlinkSync(full))
        assert(target.startsWith(sandbox), target)
        if (missing.has(target)) {
          assert.throws(() => fs.lstatSync(target), { code: 'ENOENT' })
          assert.throws(() => fs.statSync(item), { code: 'ENOENT' })
          continue
        }
        const expected = nested.get(full) || target
        assert(expected.startsWith(sandbox), expected)
        assert.equal(fs.realpathSync.native(full), expected)
        if (links === 40) {
          assert.throws(() => fs.statSync(join(root, item)), { code: 'ELOOP' })
        } else if (fs.statSync(full).isDirectory()) {
          visit(item, expected, links + 1)
        }
      }
    }
  }
  visit('', root, 0)
  return result.sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0)
}

module.exports = { paths }
