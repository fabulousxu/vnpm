'use strict'

const { call: callSync } = require('../../config-client.cjs')
const { nopt } = require('../../config-io.cjs')
const { validate } = require('./umask.js')
const descriptions = callSync('config.descriptions', null)

class Semver {}
class Umask {}

const validateSemver = (data, k, val) => {
  const v = typeof val === 'string' && callSync('config.semver', val)
  if (!v) {
    return false
  }
  data[k] = v
}

const original = nopt.typeDefs.path.validate
const validatePath = (data, k, val) => typeof val === 'string' && original(data, k, val)

const defs = { ...nopt.typeDefs, semver: { type: Semver, validate: validateSemver },
  Umask: { type: Umask, validate } }
for (const [key, description] of Object.entries(descriptions)) {
  defs[key] = { ...defs[key], description }
}
defs.path.validate = validatePath

// This nopt module is private to the vnpm development runtime.
nopt.typeDefs = defs
module.exports = defs
