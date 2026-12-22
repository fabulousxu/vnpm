'use strict'

const assert = require('node:assert/strict')
const { mkdirSync, writeFileSync, symlinkSync, linkSync, truncateSync } = require('node:fs')
const { resolve, join, relative } = require('node:path')
const { run } = require('./arb-live.cjs')
const api = require('../../workspaces/arb-discovery.cjs')
const { callSync } = require('../../workspaces/bridge.cjs')

const tests = async (compare, protect, contrast) => {
  const parent = resolve('cases')
  mkdirSync(parent)
  const bytes = Buffer.from([0, 255, 45, 13, 10])
  const mjs = '.npm-extension.mjs'
  const cjs = '.npm-extension.cjs'
  const sibling = join(parent, 'x.cjs')
  writeFileSync(sibling, bytes)
  for (let bits = 0; bits < 8; bits++) {
    const root = join(parent, 'app ' + bits)
    mkdirSync(root)
    mkdirSync(join(root, 'modules'))
    mkdirSync(join(root, 'directory.cjs'))
    writeFileSync(join(root, 'modules/中文.mjs'), bytes)
    writeFileSync(join(root, 'modules/test.cjs'), '')
    writeFileSync(join(root, 'modules/invalid.js'), 'bad')
    if (bits & 1) {
      writeFileSync(join(root, mjs), bits & 4 ? '' : bytes)
    }
    if (bits & 2) {
      writeFileSync(join(root, cjs), bytes)
    }
    for (const home of [root, root + '/', relative(process.cwd(), root), join(root, 'missing')]) {
      await compare(lib => lib.hasExtensionFile(home))
      for (const file of [undefined, null, '', false, true, [], {}, '../x.cjs', sibling,
        './modules/../' + cjs, mjs, 'modules/invalid.js', 'modules/中文.mjs', 'modules/test.cjs',
        join(root, 'modules/test.cjs'), './a.mjs/b.cjs', 'directory.cjs', 'missing', 'other.MJS']) {
        const result = await compare(lib => lib.discover(home, file))
        if (home === root && file === 'modules/中文.mjs') {
          assert.equal(result.state.error, undefined)
        }
      }
    }
  }

  for (const kind of ['final', 'parent', 'hardlink']) {
    const root = join(parent, kind)
    mkdirSync(root)
    let file = 'module.cjs'
    if (kind === 'parent') {
      symlinkSync('..', join(root, 'parent'))
      file = 'parent/x.cjs'
    } else if (kind === 'hardlink') {
      linkSync(sibling, join(root, file))
    } else {
      symlinkSync('../x.cjs', join(root, file))
    }
    const { js, candidate } = await contrast(lib => lib.discover(root, file))
    assert.deepEqual(js.state.value[1][2][3], ['buffer', bytes.toString('hex')])
    assert.equal(candidate.state.error.properties[1][0][3][1], 'EUNSAFEFILE')
  }
  const root = join(parent, 'large')
  mkdirSync(root)
  writeFileSync(join(root, mjs), '')
  truncateSync(join(root, mjs), 64 * 1024 * 1024 + 1)
  const large = await protect(lib => lib.discover(root))
  assert.equal(large.state.error.properties[1][0][3][1], 'EUNSAFEFILE')
  for (const data of [null, false, [], ['a', 2, '', null], ['/', '/', '', []],
    [root, root, mjs, []], [root, root, '', [false]], [root, root, '', [0, true]]]) {
    const result = await protect(() => callSync('arb.discovery', data))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-discovery', 'npm-extension', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
