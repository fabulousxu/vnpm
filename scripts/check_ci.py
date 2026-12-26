"""lib/utils/validate-lockfile.js and CI extension discovery without code execution."""

from itertools import product
import json
from pathlib import Path
import re
import subprocess
import tempfile

from check_data import check_values
from check_cli import snapshot
from reference import REVISION, SOURCE


def validate_lockfile_cases(env):
    """Mirror the 24 named tests in test/lib/utils/validate-lockfile.js in source order."""
    path = "test/lib/utils/validate-lockfile.js"

    def read(name):
        return subprocess.check_output(
            ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
             "cat-file", "blob", f"{REVISION}:{name}"],
            env={**env, "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""}).decode()

    titles = re.findall(r"^t\.test\('([^']+)',", read(path), re.M)
    text = read(f"tap-snapshots/{path}.test.cjs")
    raw = re.findall(r"^exports\[`" + re.escape(path) + r" TAP (.+?) > [^`]+ 1`\] = `([^`]+)`$", text, re.M)
    snapshots = dict(raw)
    if len(titles) != 24 or len(set(titles)) != 24 or len(raw) != 7 or set(snapshots) != set(titles[11:18]):
        raise AssertionError(("validate-lockfile tests or snapshots changed", titles, list(snapshots)))

    def extensions(old="h", new="h", *, rules=None, nodes=None, target=True):
        row = dict(locked=nodes or {}, ext=old, wanted=new, target=target)
        if rules is not None:
            row["rules"] = rules
        return row

    foo = dict(name="foo", version="1.0.0")
    bar = dict(name="bar", version="2.0.0")
    baz = dict(name="baz", version="3.0.0")
    two = dict(foo=foo, bar=bar)
    three = dict(two, baz=baz)
    node = dict(foo, packageExtensionsApplied=dict(selector="foo@1", dependencies=["bar"]))
    alias = dict(name="my-alias", packageName="real-pkg", version="1.0.0",
                 packageExtensionsApplied=dict(selector="real-pkg@1", dependencies=["bar"]))
    rule = {"dependencies": {"bar": "^1"}}
    rules = {"foo@1": rule}
    root = dict(name="root", version="1.0.0", isProjectRoot=True)

    def patched(pkg, name, digest):
        return dict(pkg, patched=dict(path=f"patches/{name}.patch", integrity=f"sha512-{digest}"))

    prior = dict(foo=patched(foo, "foo", "aaa"), bar=patched(bar, "bar", "bbb"), baz=baz)
    changed = dict(foo=patched(foo, "foo", "CHANGED"), bar=patched(bar, "moved", "bbb"),
                   baz=patched(baz, "baz", "ccc"))
    state = dict(name="foo", npmExtensionApplied=dict(extensionPoint="transformManifest", dependencies=["bar"]))
    rows = [
        # packageExtensions, including target.package and the direct package fallback.
        extensions("sha512-abc", "sha512-abc"),
        extensions(None, None),
        extensions(None, "sha512-abc"),
        extensions("sha512-abc", None),
        extensions("sha512-aaa", "sha512-bbb"),
        extensions(rules={}, nodes={"foo": node}),
        extensions(rules=rules, nodes={"": root, "foo": node}),
        extensions(rules=rules, target=False),
        extensions(rules={"foo": {"devDependencies": {"a": "1"}}}),
        extensions(rules={"real-pkg@1": rule}, nodes={"my-alias": alias}),
        extensions(rules={"foo": {"dependencies": {"a": "^1"}},
                          "foo@1": {"dependencies": {"b": "^1"}}}, nodes={"foo": foo}),
        # Inventory snapshots. Keep insertion order, including simultaneous failures.
        dict(locked=two, ideal=two),
        dict(locked=two, ideal=three),
        dict(locked=three, ideal=two),
        dict(locked=two, ideal=dict(foo=dict(foo, version="2.0.0"), bar=dict(bar, version="3.0.0"))),
        dict(locked=prior, ideal=changed),
        dict(locked={"foo": prior["foo"]}, ideal={"foo": foo}),
        dict(locked={}, ideal=three),
        # npmExtension, including a node carrying provenance without a root hash.
        dict(locked={}, npm="h", file="h"),
        dict(locked={}, npm=None, file=None),
        dict(locked={}, npm=None, file="h"),
        dict(locked={}, npm="h", file=None),
        dict(locked={}, npm="h1", file="h2"),
        dict(locked={"foo": state}, npm=None, file=None),
    ]
    for title, row in zip(titles, rows, strict=True):
        if title in snapshots:
            row["snapshot"] = snapshots[title]
        yield dict(test=title, **row)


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
    inputs = [*cases(), *validate_lockfile_cases(env)]
    check_values(npm, env, binary, "ci", [json.dumps(d) for d in inputs], r"""
const valid = require('./lib/utils/validate-lockfile.js')
console.log(JSON.stringify(inputs.map(s => {
  const d = JSON.parse(s)
  const locked = new Map(Object.entries(d.locked))
  const ideal = new Map(Object.entries(d.ideal || {}))
  const t = { inventory:locked, meta:{ packageExtensionsHash:d.ext, npmExtensionHash:d.npm } }
  const root = { package:{ packageExtensions:d.rules } }
  const i = { ...(d.target ? { target:root } : root), meta:{ packageExtensionsHash:d.wanted } }
  const errors = valid(locked,ideal)
  if (d.snapshot !== undefined) {
    const items = errors.map(msg => '  ' + JSON.stringify(msg) + ',\n').join('')
    const rendered = '\nArray [' + (items ? '\n' + items : '') + ']\n'
    if (rendered !== d.snapshot) throw new Error('inventory snapshot differs: ' + d.test)
  }
  return [errors,valid.validatePackageExtensions(t,i),valid.validateNpmExtension(t,d.file)]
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
