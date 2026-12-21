'use strict'

const { createHash } = require('node:crypto')
const { lstatSync, readFileSync, readdirSync } = require('node:fs')
const { resolve, join } = require('node:path')
const root = resolve(__dirname, '../.lake/build/lib/vnpm-registry')

function verify (dir) {
  const hash = createHash('sha256')
  if (!lstatSync(dir).isDirectory()) {
    throw new Error('Expected a vnpm registry runtime directory')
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
        throw new Error('Unexpected vnpm registry runtime entry')
      }
    }
  }
  visit('')
  if (hash.digest('hex') !== 'af089db248c00724e0f4497910655af084643cad05b3bf14409c15b9c49937d4') {
    throw new Error('Unexpected vnpm registry runtime digest')
  }
}

verify(root)
const library = name => require(join(root, 'node_modules', name))
module.exports = {
  fetch: library('make-fetch-happen'),
  CachePolicy: library('make-fetch-happen/lib/cache/policy.js'),
  FetchError: library('minipass-fetch').FetchError,
  NotCachedError: library('make-fetch-happen/lib/cache/errors.js').NotCachedError,
  Parser: library('jsonparse'),
  Minipass: library('minipass').Minipass,
  verify,
}
