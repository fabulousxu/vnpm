'use strict'

const { readFile } = require('node:fs/promises')
const { resolve, basename } = require('node:path')
const { call } = require('./arb-client.cjs')
const { parse } = require('./arb-lock-document.cjs')
const { glob } = require('./provider.cjs')
const step = (...args) => call('arb.manifest', args)

const read = async path => {
  let raw
  try {
    raw = await readFile(path && resolve(path, 'package.json'), 'utf8')
  } catch (error) {
    error.message = `Could not read package.json: ${error}`
    throw error
  }
  try {
    return parse(raw)
  } catch (error) {
    if (error.code === 'EJSONPARSE') {
      error.message = `Invalid package.json: ${error}`
    }
    throw error
  }
}

const normalize = async path => {
  const data = await read(path)
  if (!data) {
    throw new Error('Can not normalize without content')
  }
  if (typeof data !== 'object') {
    throw new TypeError(`Cannot use 'in' operator to search for 'bundleDependencies' in ${data}`)
  }
  if (Array.isArray(data)) {
    return { path, content: data }
  }

  let content
  if (data.directories?.bin && !data.bin) {
    const ref = data.directories.bin
    if (typeof ref !== 'string') {
      throw new TypeError('ref.replace is not a function')
    }
    const cwd = resolve(path, step('folder', ref))
    const names = await glob('**', { cwd })
    content = step('normalize', data, ref, names)
  } else {
    if (Array.isArray(data.bin)) {
      // Preserve the native path type error before normalizing the keys.
      for (const entry of data.bin) {
        basename(entry)
      }
    }
    content = step('normalize', data, null)
  }
  if (Array.isArray(content.scripts)) {
    // A JSON null cannot encode the holes left by deleting invalid scripts.
    for (const key in content.scripts) {
      if (content.scripts[key] === null) {
        delete content.scripts[key]
      }
    }
  }
  for (const key of Object.getOwnPropertySymbols(data)) {
    content[key] = data[key]
  }
  return { path, content }
}

module.exports = { normalize }
