'use strict'

const t = require('tap')
const { collectUnreviewedScripts, strictAllowScriptsError } =
  require('../vnpm-adapter/workspaces/arborist/lib/unreviewed-scripts.js')

t.test('review does not evaluate events and returns the same nodes in order', async t => {
  t.same(await collectUnreviewedScripts(), [])
  const nodes = [1, 2].map(id => ({ name: 'x' + id, extraneous: true, parent: null,
    package: { scripts: { install: 'text ' + id } } }))
  const tree = { inventory: new Set(nodes) }
  const rows = await collectUnreviewedScripts({
    tree, ignoreScripts: true, includeWhenIgnored: true, skipExtraneous: true,
  })
  t.equal(rows.length, 2)
  t.equal(rows[0].node, nodes[0])
  t.equal(rows[1].node, nodes[1])
  t.same(rows.map(e => e.scripts), [{ install: 'text 1' }, { install: 'text 2' }])
  const empty = strictAllowScriptsError([], { remediation: 'help' })
  t.equal(empty.message, '--strict-allow-scripts: 0 package(s) have install scripts not covered by allowScripts:\n\nhelp')
  t.equal(empty.code, 'ESTRICTALLOWSCRIPTS')
  const error = strictAllowScriptsError(rows, { remediation: 'help' })
  t.equal(error.message, '--strict-allow-scripts: 2 package(s) have install scripts not covered by allowScripts:\n' +
    '  x1 (install: text 1)\n  x2 (install: text 2)\nhelp')
})
