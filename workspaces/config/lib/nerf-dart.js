'use strict'

const { URL } = require('node:url')

// Use only URL components that participate in npm's directory scope.
// The second resolution also handles URL dot segments and default ports.
module.exports = url => {
  const { protocol, host, pathname } = new URL(url)
  const base = new URL('.', protocol + '//' + host + pathname)
  return '//' + base.host + base.pathname
}
