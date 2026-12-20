"""Exercise loadActual's hidden lock path and explicit filesystem fallback."""

from itertools import product
import json
import os
from pathlib import Path
import tempfile

from check_actual import ORACLE, manifest
from check_cli import snapshot
from check_data import check_values
from check_hidden import hidden_cases


def cached_cases(root):
    for text in hidden_cases(root):
        yield json.loads(text)
    for i, (stale, force, workspace, lock) in enumerate(product(
            [True, False], [True, False], [True, False], [None, 3, 5])):
        folder = root / f"hidden-{i}"
        pkg = {"dependencies": {"a": "^1"}}
        modules = folder / "node_modules"
        packages = {"node_modules/a": dict(version="1.0.0", dev=True, resolved="file:a.tgz")}
        if workspace:
            pkg.update(workspaces=["lib/*"])
            packages.update({"lib/x": dict(version="1.0.0"),
                             "node_modules/x": dict(link=True, resolved="lib/x")})
            manifest(folder / "lib/x", dict(name="x", version="2.0.0"))
        manifest(folder, pkg)
        manifest(modules / "a", dict(version="3.0.0", name="a"))
        if workspace:
            (modules / "x").symlink_to("../lib/x")
        hidden = modules / ".package-lock.json"
        hidden.write_text(json.dumps(dict(lockfileVersion=3, packages=packages)))
        if lock:
            entries = {"node_modules/a": dict(version="3.0.0", resolved="https://host/a.tgz")}
            (folder / "package-lock.json").write_text(json.dumps(dict(lockfileVersion=lock, packages=entries)))
        os.utime(hidden, (1_600_000_000, 1_600_000_000) if stale else (2_000_000_000, 2_000_000_000))
        yield dict(path=str(folder), force=force)


    for i, (root_decl, locked, kind) in enumerate(product(
            [None, "dependencies", "devDependencies"], [None, "dependencies", "devDependencies"],
            ["dev", "optional", "peer"])):
        folder = root / f"flags-{i}"
        modules = folder / "node_modules"
        manifest(folder, {root_decl: {"a": "*"}} if root_decl else {})
        entries = {}
        if locked:
            entries[""] = {locked: {"a": "*"}}
        for name in ["a", "extra"]:
            manifest(modules / name, dict(version="1.0.0", name=name))
            entries["node_modules/" + name] = {"version": "1.0.0", kind: True}
        hidden = modules / ".package-lock.json"
        hidden.write_text(json.dumps(dict(lockfileVersion=3, packages=entries)))
        os.utime(hidden, (2_000_000_000, 2_000_000_000))
        yield dict(path=str(folder))


def check_installed(npm, env, binary):
    with tempfile.TemporaryDirectory(prefix="vnpm-installed-") as tmp:
        root = Path(tmp)
        inputs = list(map(json.dumps, cached_cases(root)))
        before = snapshot(root)
        check_values(npm, env, binary, "actual", inputs, ORACLE)
        if snapshot(root) != before:
            raise SystemExit("hidden tree load changed the fixture")
