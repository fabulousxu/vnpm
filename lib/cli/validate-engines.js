'use strict'

// Only the initial JS loader runs before the Lean version check. Keep
// this adapter parseable by older Node versions to report syntax errors.
const metadata = require('../../package.json')

module.exports = function validateEngines (host, load) {
  const node = host.version
  const npm = 'v' + (metadata.name === 'vnpm' ? metadata.npmVersion : metadata.version)
  const engines = metadata.engines.node
  const range = 'This version of npm supports the following node versions: `' +
    engines + '`. You can find the latest version at https://nodejs.org/.'
  const unsupportedMessage = 'npm ' + npm + ' does not support Node.js ' + node + '. ' + range
  const events = ['uncaughtException', 'unhandledRejection']
  const off = function () {
    for (const event of events) host.removeListener(event, failed)
  }
  const failed = function (error) {
    off()
    if (!(error instanceof SyntaxError)) throw error
    console.error('ERROR: npm ' + npm + ' is known not to run on Node.js ' + node + '.  ' + range + '\n\nERROR:')
    console.error(error)
    return host.exit(1)
  }
  for (const event of events) host.on(event, failed)
  try {
    const cli = load()
    return cli(host, { node, npm, engines, unsupportedMessage, off })
  } catch (error) {
    return failed(error)
  }
}
