'use strict'

// Observe only the SBOM formatter imported by this particular test file.
// The reference pass captures inputs before the formatter can mutate them.
// The second pass returns the Lean batch outputs in the same call order.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const Module = require('node:module')
const path = require('node:path')
const { format, requests, answers, trace } = JSON.parse(process.env.VNPM_SBOM_TAP)
const test = path.resolve('test/lib/utils/sbom-' + format + '.js')
const fromTest = Module.createRequire(test)
const request = '../../../lib/utils/sbom-' + format + '.js'
const original = fromTest.resolve(request)
const method = format + 'Output'
const read = file => fs.readFileSync(file, 'utf8').trimEnd().split('\n').map(s => JSON.parse(s))
const inputs = requests && read(requests)
const documents = answers && read(answers)
assert.equal(Boolean(inputs), Boolean(documents))
assert.equal(test, process.argv[1])
assert.equal(original, path.resolve('lib/utils/sbom-' + format + '.js'))
for (const dep of ['tap', 'ajv', 'ajv-formats', 'ajv-formats-draft2019']) {
  assert(fromTest.resolve(dep).startsWith(path.resolve('node_modules') + path.sep))
}

// Keep the original schema assertions on all snapshots. Additionally check
// each live output, including those without snapshots, before TAP sees it.
function validator () {
  const Ajv = fromTest('ajv')
  if (format === 'spdx') {
    return new Ajv().compile(fromTest('../../schemas/spdx/spdx-2.3.schema.json'))
  }
  assert.equal(format, 'cyclonedx')
  const schemas = ['spdx', 'jsf-0.82', 'bom-1.5'].map(n =>
    fromTest('../../schemas/cyclonedx/' + n + '.schema.json'))
  const ajv = new Ajv({ strict: false, schemas })
  fromTest('ajv-formats')(ajv)
  fromTest('ajv-formats-draft2019')(ajv)
  return ajv.getSchema('http://cyclonedx.org/schema/bom-1.5.schema.json')
}

function project ({ npm, nodes, packageType, packageLockOnly }) {
  // The fixtures may repeat identical objects, include out-of-set edge
  // targets, or give a link and its target the same display location.
  // Assign graph keys by identity before crossing the JSON boundary.
  const slot = new Map()
  for (const n of nodes) {
    if (!slot.has(n)) {
      const shared = n.isLink && nodes.some(other => other !== n && other.location === n.location)
      slot.set(n, shared ? '@link/' + slot.size : n.location)
    }
  }
  assert.equal(new Set(slot.values()).size, slot.size)
  assert(!slot.has(undefined) && ![...slot.values()].includes('@outside'))
  const target = to => to ? (slot.get(to) ?? '@outside') : null
  const items = nodes.map(node => {
    const { edgesOut = [], linksIn = [], target: link, ...fields } = node
    return {
      ...fields,
      slot: slot.get(node),
      link: target(link),
      links: [...linksIn].map(n => n.location),
      edges: [...edgesOut.values()].map(e => ({ dest: target(e.to), kind: e.type })),
    }
  })
  return JSON.stringify({ format, version: npm.version, packageType, packageLockOnly, items })
}

const validate = validator()
const load = Module._load
let imports = 0
let calls = 0
Module._load = function (id, parent, ...rest) {
  if (parent?.filename !== test || id !== request) {
    return load.call(this, id, parent, ...rest)
  }
  imports++
  const reference = documents ? null : load.call(this, id, parent, ...rest)[method]
  return {
    [method]: opts => {
      const index = calls++
      const input = project(opts)
      if (documents) {
        assert.deepEqual(JSON.parse(input), inputs[index])
      }
      const output = documents ? documents[index] : reference(opts)
      assert(validate(output), JSON.stringify(validate.errors))
      fs.appendFileSync(trace + '.requests.jsonl', input + '\n')
      fs.appendFileSync(trace + '.documents.jsonl', JSON.stringify(output) + '\n')
      return output
    },
  }
}

process.on('exit', () => {
  assert.equal(imports, 1)
  assert.equal(Boolean(require.cache[original]), !documents)
  assert.equal(calls, format === 'cyclonedx' ? 27 : 17)
  if (documents) {
    assert.equal(inputs.length, calls)
    assert.equal(documents.length, calls)
  }
})
