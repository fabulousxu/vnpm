'use strict'

const { createHash } = require('node:crypto')
// Provider integrity must be measured against the files on disk even when
// callers substitute the fs module used for project or certificate access.
const { lstatSync, readFileSync, readdirSync } = process.getBuiltinModule('node:fs')
const { join } = require('node:path')
function verify (dir, expected) {
  const hash = createHash('sha256')
  if (!lstatSync(dir).isDirectory()) {
    throw new Error('Expected a vnpm runtime directory')
  }
  const visit = relative => {
    for (const name of readdirSync(join(dir, relative)).sort()) {
      const key = join(relative, name)
      const file = join(dir, key)
      const stat = lstatSync(file)
      if (stat.isDirectory()) {
        visit(key)
      } else if (stat.isFile()) {
        hash.update(key).update('\0').update(createHash('sha256').update(readFileSync(file)).digest())
      } else {
        throw new Error('Unexpected vnpm runtime entry')
      }
    }
  }
  visit('')
  if (hash.digest('hex') !== expected) {
    throw new Error('Unexpected vnpm runtime digest')
  }
}

module.exports = verify
