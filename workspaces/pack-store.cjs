'use strict'

const { resolve } = require('node:path')
const { send } = require('./binary.cjs')
const { measurements } = require('./pack-digest.cjs')

const write = async (tarball, pkg, destination, dryRun, claim = tarball.integrity) => {
  try {
    return await send('pack.save', [['file', resolve(destination), pkg, dryRun], claim], tarball)
  } catch (error) {
    if (typeof error.errno === 'number') {
      // fs.promises.writeFile exposes errno before code in enumerable order.
      const { errno, code, syscall, path } = error
      throw Object.assign(new Error(error.message), { errno, code, syscall, path })
    }
    throw error
  }
}
const put = (tarball, cache) =>
  send('pack.save', [['cache', resolve(cache), tarball.from], tarball.integrity], tarball)
const get = (cache, claim) => send('pack.cached', [resolve(cache), claim])

const record = (tarball, cache, claim, opts) => send('pack.record', [
  resolve(cache), tarball.from, tarball.integrity, measurements(claim, opts),
], tarball)

module.exports = { write, put, get, record }
