'use strict'

const { send } = require('./registry.cjs')
const { JSONStream } = require('./json-stream.cjs')

// Keep preparation synchronous for interfaces that expose validation
// errors before returning the stream or promise.
const receive = ({ path, reply, options }) => {
  if (reply === 'json') {
    return send(path, options).then(response => response.json())
  }
  if (reply === 'ignore') {
    return send(path, options)
  }
  const stream = new JSONStream(reply, options.mapJSON)
  const fail = error => stream.emit('error', error)
  send(path, options).then(response => {
    response.body.on('error', fail).pipe(stream)
  }).catch(fail)
  return stream
}

module.exports = { receive }
