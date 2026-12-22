'use strict'

const { flags, plan, convert } = require('../../config-field.cjs')

const parseField = (f, key, opts, listElement = false) => {
  if (typeof f !== 'string' && !Array.isArray(f)) {
    return f
  }
  const { platform, types, home, env } = opts
  const kind = flags(types[key], listElement, platform)
  if (Array.isArray(f)) {
    return kind[6] ? f.map(item => parseField(item, key, opts, true)) : f
  }
  const [instruction] = plan([[...kind, f]])
  return convert(instruction, env, home, entries => parseField(entries, key, opts))
}

module.exports = parseField
