"""Resolve dependencies of workspace and linked targets across enclosing folders."""

from itertools import product
import json
from pathlib import Path
import tempfile

from check_actual import manifest, ORACLE
from check_cli import snapshot
from check_data import check_values


def cases(root):
    for i, (dest, kind, present, fallback) in enumerate(product(
            ["packages/x", "../common/x", "node_modules/.store/x@1/node_modules/x"],
            ["dependencies", "optionalDependencies", "peerDependencies", "devDependencies"],
            ["local", "ancestor", "top", "absent"], [True, False])):
        project = root / str(i) / "project"
        manifest(project, {"name": "app", "dependencies": {"x": "*"}})
        target = (project / dest).resolve()
        manifest(target, {"name": "x", "version": "1.2.0", kind: {"@org/b": "1"}})
        modules = project / "node_modules"
        modules.mkdir(exist_ok=True)
        (modules / "x").symlink_to(target)
        parent = target.parent.parent if ".store" in dest else target.parent
        if present in ("local", "ancestor"):
            candidate = (target if present == "local" else parent) / "node_modules/@org/b"
            manifest(candidate, {"name": "@org/b", "version": "1.1.0", "dependencies": {"c": "*"}})
        manifest(parent / "node_modules/c", {"name": "c", "version": "1.0.0",
                                          "dependencies": {"@org/b": "1"}})
        manifest(parent / "node_modules/unrelated", {"name": "unrelated"})
        if fallback or present == "top":
            manifest(modules / "@org/b", {"name": "@org/b", "version": "2.0.0"})
        yield dict(path=str(project))


def check_ancestors(npm, env, binary):
    with tempfile.TemporaryDirectory(prefix="vnpm-ancestors-") as tmp:
        root = Path(tmp)
        inputs = list(map(json.dumps, cases(root)))
        before = snapshot(root)
        check_values(npm, env, binary, "actual", inputs, ORACLE)
        if snapshot(root) != before:
            raise SystemExit("ancestor discovery changed fixture files")
