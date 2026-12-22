'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const relative = require('../../workspaces/arborist/lib/relpath.js')
const retire = require('../../workspaces/arborist/lib/retire-path.js')
const version = require('../../workspaces/arborist/lib/version-from-tgz.js')
const { callSync } = require('../../workspaces/bridge.cjs')

const tests = async (compare, protect) => {
  const previous = old('@npmcli/arborist/lib/retire-path.js')
  const legacy = old('@npmcli/arborist/lib/version-from-tgz.js')
  const paths = ['', '.', '..', '/', '//', '../a/../b', '//z//a', 'x/', '/a/b', './a/b/', 'a//b//',
    '../..', 'C:\\a\\b', 'foo\\bar/x', '/home/文件', '/home/.x/../é', '.git', '.git/sub', '😀', 'a b',
    'line\nnext', 0, true, null, undefined, {}]
  for (const source of paths) {
    await compare(lib => (lib === relative ? retire : previous)(source))
    for (const target of paths) {
      await compare(lib => lib(source, target))
    }
  }
  for (const name of ['p', '@s/p', '@s%2Fp', 'other', '', null, undefined, false, 1, {}]) {
    for (const path of [
      'p-1.0.0.tgz', 'p-1.0.0.tgz/', 'p-1.0.0-rc.1.tgz', 'p-2.3.4+build.42.tgz', 'p-latest.tgz',
      'p-01.0.0.tgz', 'p-v1.2.3.tgz', 'p-1.0.0.tgz.bak', 'p-.tgz', 'p-1.tgz', '-1.0.0.tgz',
      'dir/p-1.0.0.tgz', '/x/p-1.0.0.tgz', 'file:///p-1.0.0.tgz',
      'https:/host/x/p-1.2.3.tgz', 'http://x/y/z/p-1.0.0.tgz', 'http://x/p/-/p-1.0.0.tgz/',
      'https://host/q/-/@x%2Fp/-/p-1.2.3.tgz', 'https://host/path/@x%2fp/-/p-1.2.3.tgz',
      'https://host/@x/p/-/p-1.0.0.tgz', 'https://host/p/-/p-1.2.3.tgz?a',
      'https://host/x/../p/-/p-1.2.3.tgz', 'http://x/-/-/p-1.2.3.tgz',
      'https://host/p/-/x-1.2.3.tgz', 'http://user:synthetic@host/p/-/p-1.0.0.tgz',
      'http://[bad]/p-1.0.0.tgz', null, undefined, false, 1, {},
    ]) {
      await compare(lib => (lib === relative ? version : legacy)(name, path))
    }
  }
  for (const [method, payload] of [['paths', []], ['paths', ['relative', '', 0]], ['retire', []],
    ['retire', ['', '', 1]], ['paths', ['version', null, 1]], ['paths', ['version', [], 'p.tgz', null]]]) {
    const result = await protect(() => callSync('arb.' + method, payload))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-paths', 'relpath', relative, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
