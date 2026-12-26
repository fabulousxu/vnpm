'use strict'

const assert = require('node:assert/strict')

// The caller resolves both helpers inside the disposable npm export. The
// documents contain only identifiers, source metadata and policy values.
const inbound = item => ({
  resolved: item.resolved,
  edgesIn: new Set(item.edges || []),
  isRegistryDependency: !!item.registry,
})

const subject = (item, base) => item === null ? null : {
  ...item,
  ...inbound(item),
  linksIn: new Set((item.links || []).map(inbound)),
  root: { path: base, realpath: base },
}

const edit = result => [
  JSON.stringify(result.allowScripts),
  result.changes.map(({ key, change }) => [key, change]),
  result.warning === undefined ? [] : [result.warning],
]

module.exports = (inputs, writer, isScriptAllowed) => inputs.map(text => {
  const row = JSON.parse(text)
  const nodes = row.nodes.map(n => subject(n, row.base))
  const [sample] = nodes
  switch (row.action) {
    case 'keys':
      return nodes.map(n => [writer.nameKeyFor(n), writer.versionedKeyFor(n)])
    case 'single':
      return row.keys.map(key => writer.isSingleVersionPin(key))
    case 'roundtrip': {
      const key = writer.versionedKeyFor(sample)
      assert.equal(typeof key, 'string')
      return [key, isScriptAllowed(sample, { [key]: true })]
    }
    case 'targets': {
      // A remote archive can match a denial but have no trusted group
      // name. Keep the upstream warning assertion here. The Lean CLI
      // checks identity before it invokes the writer on a named group.
      const result = writer.applyApprovalForPackage(row.existing, nodes, { pin: true })
      assert.match(result.warning, /denied|versioned deny/)
      assert.deepStrictEqual(result.allowScripts, row.existing)
      assert.deepStrictEqual(result.changes, [])
      return row.keys.map(key => writer.keyTargetsNode(key, sample))
    }
    case 'approve':
    case 'deny': {
      if (nodes.length > 1) {
        const identity = writer.nameKeyFor(sample)
        assert.ok(identity, row.test)
        assert.ok(nodes.every(n => writer.nameKeyFor(n) === identity), row.test)
      }
      const apply = existing => {
        const before = structuredClone(existing)
        const result = row.action === 'deny'
          ? writer.applyDenyForPackage(existing, nodes)
          : Object.hasOwn(row, 'pin')
            ? writer.applyApprovalForPackage(existing, nodes, { pin: row.pin })
            : writer.applyApprovalForPackage(existing, nodes)
        assert.deepStrictEqual(existing, before, row.test)
        return result
      }
      const first = apply(row.existing)
      if (!row.repeat) {
        return edit(first)
      }
      const second = apply(first.allowScripts)
      assert.deepStrictEqual(second.allowScripts, first.allowScripts, row.test)
      assert.deepStrictEqual(second.changes, [], row.test)
      return [edit(first), edit(second)]
    }
    default:
      throw new Error('Unknown approval operation ' + row.action)
  }
})
