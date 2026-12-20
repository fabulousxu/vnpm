"""Compare physical installations, error nodes and lock decoration with loadActual."""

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
        const {path, legacy, install, global, force} = JSON.parse(text)
        try {
          const arb = new Arborist({path, legacyPeerDeps:!!legacy, installLinks:!!install,
            global:!!global, offline:true, ignoreScripts:true, ignoreExtension:true})
          const tree = await arb.loadActual({forceActual:!!force})
          // Filesystem discovery resolves concurrent promises. Compare the inventory by location.
          const items = render(tree, true, true, true)
          items.sort((x,y) => x[0] < y[0] ? -1 : x[0] > y[0] ? 1 : 0)
          results.push(items)
        } catch (e) { results.push([e.code || '',e.message]) }
      }
      console.log(JSON.stringify(results))
    }
    run()
"""


def manifest(folder, pkg):
    folder.mkdir(parents=True, exist_ok=True)
    if pkg is not None:
        (folder / "package.json").write_text(pkg if isinstance(pkg, str) else json.dumps(pkg))


def cases(root):
    folder = export_locks(root)
    for project in sorted(folder.iterdir()):
        if (project / "node_modules").is_dir():
            yield dict(path=str(project), force=True)
    for i, pkg in enumerate([None, {}, "{", "", "null", '{"name":"app","version":"1.2.3"}']):
        project = root / f"errors-{i}"
        manifest(project, pkg)
        for name, content in [("broken", "{"), ("empty", None), ("ok", {}),
                              ("@org/pkg", {"version": "2.3.4"}), ("@org/.retired", None), (".bin", {})]:
            manifest(project / "node_modules" / name, content)
        (project / "node_modules/dead").symlink_to("../nowhere")
        (project / "node_modules/loop").symlink_to("loop")
        (project / "node_modules/file").write_text("")
        yield dict(path=str(project))
    for i, (version, legacy, install, workspace, link) in enumerate(product(
            [None, "", "1.0.0", "2.1.0"], [True, False], [True, False], [True, False], [True, False])):
        project = root / f"sample-{i}"
        deps = {"a": "^1", "missing": "2", "x": "file:lib/x"}
        pkg = dict(name="project", version="1.0.1", dependencies=deps, devDependencies={"@org/b": "*"})
        if workspace:
            pkg.update(workspaces=["lib/*"])
        manifest(project, pkg)
        modules = project / "node_modules"
        manifest(modules / "a", dict(name="a", version="1.0.0", dependencies={"x": "^2"},
                                     peerDependencies={"@org/b": "1"}, _resolved="https://host/a.tgz"))
        manifest(modules / "a/node_modules/@org/b", dict(name="b", version="1.2.0"))
        manifest(modules / "@org/b", dict(name="@org/b", version="2.0.0",
                                          funding="https://fund.test", devDependencies={"ignore": "*"}))
        manifest(project / "lib/x", dict(name="x", version="2.0.0", devDependencies={"a": "1"}))
        manifest(project / "lib/x/node_modules/k", dict(name="k", version="1.0.0"))
        if link:
            (modules / "x").symlink_to("../lib/x")
        if version is not None:
            data = {"": pkg, "node_modules/a": dict(version=version, resolved="file:tar/a.tgz",
                                                      integrity="sha512-demo"),
                    "node_modules/@org/b": dict(version="2.0.0", resolved="https://host/b.tgz")}
            (project / "package-lock.json").write_text(json.dumps(dict(lockfileVersion=3, packages=data)))
        yield dict(path=str(project), legacy=legacy, install=install)
    for i, link in enumerate([True, False]):
        project = root / f"global-{i}"
        project.mkdir()
        lib = project / "lib" if link else project / "node_modules/z"
        manifest(lib, dict(name="z", version="1.0.0", devDependencies={"a": "2"}))
        if link:
            (project / "node_modules").mkdir()
            (project / "node_modules/z").symlink_to("../lib")
        yield {"path": str(project), "global": True}


def check_actual(npm, env, binary):
    with tempfile.TemporaryDirectory(prefix="vnpm-actual-") as td:
        root = Path(td)
        inputs = list(map(json.dumps, cases(root)))
        before = snapshot(root)
        check_values(npm, env, binary, "actual", inputs, ORACLE)
        if snapshot(root) != before:
            raise SystemExit("actual graph loading changed fixture files")
