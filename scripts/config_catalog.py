"""Read inert @npmcli/config metadata from the pinned, isolated Git export."""

import json
from pathlib import Path
import subprocess
import tempfile

from reference import ROOT, export_reference, isolated_env

CATALOG = ROOT / "workspaces/config/catalog.json"
READ = r"""
const types = require('@npmcli/config/lib/type-defs.js')
const names = new Map(Object.entries(types).map(([k, v]) => [v.type, k]))
// Observe constructor arguments before any descriptions, usage strings
// or flags are synthesized. No JS code is copied into the output table.
const ctor = require.resolve('@npmcli/config/lib/definitions/definition.js')
require(ctor)
require.cache[ctor].exports = class Raw {
  constructor (key, fields) {
    return [key, fields]
  }
}
const entries = Object.entries(require('@npmcli/config/lib/definitions/definitions.js'))
const functions = entries.map(([, [, v]]) => v.flatten).filter(Boolean)
const shared = functions.find(f => functions.indexOf(f) !== functions.lastIndexOf(f))
if (entries.length !== 191 || functions.length !== 155 ||
    functions.filter(f => f === shared).length !== 102 || new Set(functions).size !== 54) {
  throw Error('Unexpected definition inventory ' + [entries.length, functions.length,
    functions.filter(f => f === shared).length, new Set(functions).size])
}
const encode = value => {
  if (names.has(value)) return { ctor: names.get(value) }
  if (Array.isArray(value)) return value.map(encode)
  if (value === null || ['number', 'boolean', 'string'].includes(typeof value)) return value
  throw Error('Unhandled configuration type')
}
const data = entries.map(([name, [key, props]]) => {
  if (name !== key || !Object.hasOwn(props, 'default')) throw Error(name)
  // Bookmarks maintain the observable property order. Actual defaults
  // come from Lean, including platform, environment and TTY choices.
  props.default = null
  props.type = key === 'local-address' ? null : encode(props.type)
  if (props.flatten) {
    if (props.flatten.name !== 'flatten' || props.flatten.length !== 3) throw Error(name)
    props.flatten = props.flatten === shared ? 'copy' : 'special'
  }
  return [key, props]
})
console.log(JSON.stringify(data, (_, value) => {
  if (value === undefined || typeof value === 'function') throw Error('Non-data field')
  return value
}))
"""


def generate(npm, env):
    node = ["node", "--no-global-search-paths", "-e", READ]
    data = json.loads(subprocess.check_output(node, cwd=npm, env=env, timeout=30))
    return json.dumps({
        "source": "npm 12.2.3 @npmcli/config 11.2.1 (see docs/npm-LICENSE)",
        "entries": data,
    }, ensure_ascii=False, indent=2) + "\n"


def check_catalog(npm, env):
    if CATALOG.read_text() != generate(npm, env):
        raise SystemExit("configuration metadata differs from pinned npm")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vnpm-catalog-") as td:
        base = Path(td)
        npm = base / "npm"
        export_reference(npm)
        print(generate(npm, isolated_env(base)), end="")
