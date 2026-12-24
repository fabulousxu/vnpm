'use strict'

const { resolve } = require('node:path')
const check = require('./verify.cjs')
const root = resolve(require('./runtime-root.cjs'), 'lib/vnpm-sigstore')
check(root, '29df3f33fae94d8c2796533b07792497effb782f90820db5a33f123089660b9b')
module.exports = require(resolve(root, 'node_modules/sigstore'))
