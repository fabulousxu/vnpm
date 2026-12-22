'use strict'

const catalog = require('../../../config-catalog.cjs')
const create = require('../../../config-definitions.cjs')

module.exports = create(catalog())
