'use strict'

class JSONParseError extends SyntaxError {
  constructor (systemError, [position, message]) {
    super(message)
    Object.assign(this, { position, code: 'EJSONPARSE', systemError })
  }
  get name () { return this.constructor.name }
  set name (value) {}
  get [Symbol.toStringTag] () { return this.constructor.name }
}

module.exports = JSONParseError
