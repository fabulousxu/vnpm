'use strict'

const { resolve } = require('node:path')
const { call } = require('./bridge.cjs')
const pure = require('./arb-client.cjs')

const key = (name, id) => pure.call('arb.reportCache', [name, String(id)])
const get = (cache, { name, id }) => call('arb.reportFile', [resolve(cache), name, id, null])
const put = (cache, { name, id }, data) => call('arb.reportFile', [resolve(cache), name, id, data])

module.exports = { key, get, put }
