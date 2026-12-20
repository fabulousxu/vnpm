"""Load virtual trees from untouched temporary data-only Arborist fixtures."""

from itertools import product
import json
from pathlib import Path
import tempfile

from check_cli import snapshot
from check_data import check_values
from check_graph import RENDER
from lock_fixtures import export_locks


ORACLE = RENDER + """
    const Arborist = require('@npmcli/arborist')
    async function run () {
      const results = []
      for (const text of inputs) {
        const {path, legacy, install} = JSON.parse(text)
        try {
          const arb = new Arborist({ path, legacyPeerDeps:!!legacy, installLinks:!!install,
                                     offline:true, ignoreScripts:true })
          const tree = await arb.loadVirtual()
          results.push(render(tree, true, true))
        } catch (e) { results.push([e.code || '', e.message]) }
      }
      console.log(JSON.stringify(results))
    }
    run()
"""


def cases(root):
    fixtures = export_locks(root)
    for lock in sorted(fixtures.rglob("package-lock.json")):
        yield dict(path=str(lock.parent))
    for i, text in enumerate([None, "", "null", "{", "{}", '{"lockfileVersion":5}',
                              '{"lockfileVersion":2,"packages":{"":{"name":"x"}}}',
                              '{"lockfileVersion":3,"packages":{"node_modules/a":{"link":true,"resolved":"lib/x"}}}']):
        project = root / f"bad-{i}"
        project.mkdir()
        if text is not None:
            (project / "package-lock.json").write_text(text)
        yield dict(path=str(project))
    for i, (changed, kind, legacy, install, ws, manifest) in enumerate(product(
            [False, True], ["dependencies", "peerDependencies", "devDependencies", "optionalDependencies"],
            [True, False], [True, False], [True, False], [None, "1.0.0", "2.0.0"])):
        project = root / f"app-{i}"
        project.mkdir()
        decl = {"name": "app", kind: {"a": "^1"}}
        if kind == "peerDependencies":
            decl["peerDependenciesMeta"] = {"a": {"optional": True}}
        if ws:
            decl.update(workspaces=["packages/*"])
        packages = {"": decl, "node_modules/a": {"version": "1.2.0", "dependencies": {"b": "*"},
                    "dev": kind == "devDependencies", "optional": kind == "optionalDependencies"},
                    "node_modules/b": dict(version="1.0.0", resolved="file:b.tgz", peer=True),
                    "node_modules/extra": dict(version="0.0.1", resolved="github:a/b", extraneous=True),
                    "node_modules/x": dict(link=True, resolved="packages/x"),
                    "packages/x": {"name": "x", "version": "1.0.0", "dependencies": {"a": "*"}}}
        (project / "package-lock.json").write_text(json.dumps(dict(lockfileVersion=3, packages=packages)))
        if changed:
            decl[kind]["a"] = "^2"
        (project / "package.json").write_text(json.dumps(decl))
        if manifest:
            target = project / "packages/x"
            target.mkdir(parents=True)
            (target / "package.json").write_text(json.dumps(dict(name="x", version=manifest)))
        yield dict(path=str(project), legacy=legacy, install=install)


def check_virtual(npm, env, binary):
    with tempfile.TemporaryDirectory(prefix="vnpm-virtual-") as td:
        root = Path(td)
        inputs = list(map(json.dumps, cases(root)))
        before = snapshot(root)
        check_values(npm, env, binary, "virtual", inputs, ORACLE)
        if snapshot(root) != before:
            raise SystemExit("virtual graph loading changed fixture files")
