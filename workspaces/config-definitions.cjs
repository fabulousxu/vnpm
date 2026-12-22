'use strict'

const { build } = require('./config-definition.cjs')
const { projections, bind, project } = require('./config-projection.cjs')
const selection = require('./config-selection.cjs')
const agent = require('./config-agent.cjs')

const create = ({ rows, ...metadata }) => {
  const { known, flatten: copy } = projections(rows.map(([k]) => k))
  const definitions = build(rows)
  for (const [name, def] of Object.entries(definitions)) {
    if (def.flatten === 'copy') {
      def.flatten = copy
    } else if (def.flatten) {
      const descriptor = known.get(name)[2]
      const convert = descriptor ? bind(descriptor) : selection.bind(name, definitions, copy) ||
        agent.bind(name, definitions)
      if (!convert) {
        throw new Error('Unknown config mapping ' + name)
      }
      def.flatten = convert
    }
  }

  const flatten = (obj, flat = {}) => {
    const entries = Object.entries(obj)
    const keys = entries.map(([key]) => key).filter(key => !known.has(key))
    const extra = keys.length && project(keys)
    for (const [key, value] of entries) {
      const rule = definitions[key]
      if (rule?.flatten) {
        rule.flatten(key, obj, flat)
      } else if ((known.get(key) || extra.get(key))[1]) {
        flat[key] = value
      }
    }
    return flat
  }
  const { defaults, nerfDarts, proxyEnv, shorthands } = metadata
  return { defaults, definitions, flatten, nerfDarts, proxyEnv, shorthands }
}

const shared = create(require('./config-catalog.cjs')())
module.exports = { create, shared }
