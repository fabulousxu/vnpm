'use strict'

module.exports = decide => (version, rule) => {
  if (!version || typeof rule !== 'string') {
    return false
  }
  if (typeof version === 'string') {
    return decide('version', version, rule)
  }
  const how = decide('foreign', rule)
  if (how === 'prerelease') {
    return !version.prerelease.length
  }
  if (how === 'invalid') {
    throw new TypeError('Invalid version. Must be a string. Got type "' + typeof version + '".')
  }
  return false
}
