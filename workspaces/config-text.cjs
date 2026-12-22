'use strict'

// Match JS evaluation order. An escaped reference still invokes its
// getter, but null or Symbol results are not coerced in that case.
const expand = (parts, env) => {
  let result = ''
  for (const part of parts) {
    if (typeof part === 'string') {
      result += part
    } else {
      const [key, fallback, escaped] = part
      const value = env[key] !== undefined ? env[key] : fallback
      result += escaped === null ? value : escaped
    }
  }
  return result
}

module.exports = { expand }
