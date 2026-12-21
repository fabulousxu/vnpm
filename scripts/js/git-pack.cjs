'use strict'

const { snapshot } = require('./archive-http.cjs')
const { spec, opts } = JSON.parse(require('node:fs').readFileSync(0, 'utf8'))
const git = require('../../workspaces/pack-git.cjs')
const source = require('../../workspaces/pack-source.cjs')

const main = async () => {
  const candidate = async () => git.build(spec, await source.plan(spec, opts), opts)
  const pack = process.argv[2] === 'vnpm' ? candidate : require(process.argv[2])
  const events = []
  const listener = (...event) => events.push(event)
  let result
  process.on('log', listener)
  try {
    result = { ok: snapshot(await pack(spec, opts)) }
  } catch (e) {
    result = { error: { name: e.name, message: e.message, type: e.constructor.name, keys: Object.keys(e), own: e } }
  } finally {
    process.removeListener('log', listener)
  }
  process.stdout.write(JSON.stringify({ result, events }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
