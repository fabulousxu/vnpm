"""lib/utils/validate-lockfile.js and CI extension discovery without code execution."""

from itertools import product
import json
from pathlib import Path
import tempfile

from check_data import check_values
from check_cli import snapshot


def cases():
    patches = [None, {}, {"path": "p.patch", "integrity": "sha512-A"},
               {"path": "q.patch", "integrity": "sha512-A"}, {"path": "p.patch", "integrity": "sha512-B"}]
    for prior, applied, version, present in product(patches, patches, ["1.0.0", "1.2.0"], [False, True]):
        locked = {"unused": {"name": "z", "version": "2.0.0"}}
        if present:
            locked["node_modules/p"] = {"name": "p", "version": "1.0.0", "patched": prior}
        ideal = {"node_modules/p": {"name": "p", "version": version, "patched": applied},
                 "node_modules/missing": {"name": "missing", "version": "3.0.0"}}
        yield dict(locked=locked, ideal=ideal)
        del ideal["node_modules/missing"]
        yield dict(locked=locked, ideal=ideal)
    for old, new, applied in product([None, "a", "b"], [None, "a", "b"], [False, True]):
        node = {"name": "p", "version": "1.0.0", "npmExtensionApplied": {"hash": "a"} if applied else None}
        yield dict(npm=old, file=new, ext=new, wanted=old, locked={"node_modules/p": node})
    groups = [{}, {"p": {}}, {"p@1": {}}, {"p@2": {}}, {"p": {}, "p@^1": {}},
              {"p@2": {}, "p@^1": {}}, {"alias": {}}, {"p": {"os": "x"}}, "not an object"]
    for rules, key, version, role in product(groups, [None, "p", "p@1", "bad"], ["1.1.0", "2.0.0"],
                                              ["root", "workspace", "package", "alias"]):
        node = {"name": "alias" if role == "alias" else "p", "version": version, "packageName": "p",
                "isWorkspace": role == "workspace", "isProjectRoot": role == "root"}
        if key is not None:
            node["packageExtensionsApplied"] = {"selector": key}
        yield dict(locked={"" if role == "root" else "node_modules/p": node}, rules=rules)


def check_ci(npm, env, binary):
    check_values(npm, env, binary, "ci", [json.dumps(d) for d in cases()], """
const valid = require('./lib/utils/validate-lockfile.js')
console.log(JSON.stringify(inputs.map(s => {
  const d = JSON.parse(s)
  const locked = new Map(Object.entries(d.locked))
  const ideal = new Map(Object.entries(d.ideal || {}))
  const t = { inventory:locked, meta:{ packageExtensionsHash:d.ext, npmExtensionHash:d.npm } }
  const i = { package:{ packageExtensions:d.rules }, meta:{ packageExtensionsHash:d.wanted } }
  return [valid(locked,ideal),valid.validatePackageExtensions(t,i),valid.validateNpmExtension(t,d.file)]
})))
""")
    with tempfile.TemporaryDirectory(dir=env["TMPDIR"]) as td:
        base = Path(td)
        fixtures = []
        for i, (mjs, cjs) in enumerate(product([None, b"", b"throw new Error()", b"\xff\x00"],
                                             [None, b"", b"throw new Error()", b"\xff\x00"])):
            root = base / str(i)
            root.mkdir()
            for name, body in [(".npm-extension.mjs", mjs), (".npm-extension.cjs", cjs), ("explicit.cjs", mjs)]:
                if body is not None:
                    (root / name).write_bytes(body)
            for file in ["", ".npm-extension.mjs", "explicit.cjs", "../outside.mjs", "x.js"]:
                fixtures.append(json.dumps({"root": str(root), "file": file}))
        before = snapshot(base)
        check_values(npm, env, binary, "extensionHash", fixtures, """
const {NpmExtension} = require('@npmcli/arborist')
console.log(JSON.stringify(inputs.map(s => {
  const {root, file} = JSON.parse(s)
  try { return new NpmExtension({root,extensionFile:file}).hash }
  catch(e) { if(!e.code) throw e; return [e.code,e.message] }
})))
""")
        if snapshot(base) != before:
            raise AssertionError("extension discovery changed a fixture")
