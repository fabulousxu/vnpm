"""Hidden lock freshness under explicitly assigned timestamps, no wall-clock races."""

import json
import os
from pathlib import Path
import tempfile

from check_cli import snapshot
from check_data import check_values
from check_lock import options, ORACLE


def hidden_cases(root):
    # workspaces/arborist/test/shrinkwrap.js 'hidden lockfile only used if up to date'
    # and 'hidden lockfile understands symlinks'.
    cases = []
    epoch_ns = 1_612_345_678_000_000_000
    def add(packages, dirs=(), links=None, newer=None, version=3, raw=None):
        case = root / str(len(cases))
        hidden = case / "node_modules/.package-lock.json"
        hidden.parent.mkdir(parents=True)
        (case / "package-lock.json").write_text('{"lockfileVersion":8}')
        (case / "yarn.lock").write_text("not used in hidden mode")
        if packages is not None:
            data = dict(name="test", lockfileVersion=version, packages=packages)
            hidden.write_text(json.dumps(data, indent=2) if raw is None else raw)
        for name in dirs:
            target = case / name
            target.mkdir(exist_ok=True, parents=True)
            (target / "package.json").write_text("{}")
        for name, dest in (links or {}).items():
            path = case / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.symlink_to(case / dest, target_is_directory=True)
        for path in case.rglob("*"):
            if not path.is_symlink():
                delta = (newer or {}).get(path.relative_to(case).as_posix(), 0)
                value = epoch_ns + int(delta * 1_000_000)
                os.utime(path, ns=(value, value))
        cases.append(options(case, "2", True))

    add(None)
    add({}, raw="{")
    add({}, raw="")
    for version in [1, 2, 3, 4, 5]:
        add({}, version=version)
        add({}, ["node_modules/x"], version=version)
    for delta in [-1000, 0, 1, 9.9, 10, 10.3, 10.6, 11, 1000]:
        for name in ["node_modules", "node_modules/a", "node_modules/a/package.json"]:
            add({"node_modules/a": {}}, ["node_modules/a"], newer={name: delta})
    for dep in ["a", "@scope/pkg", "a/node_modules/b", "a/node_modules/@scope/b"]:
        path = "node_modules/" + dep
        parent = {"node_modules/a": {}} if "/" in dep and dep.startswith("a/") else {}
        add({**parent, path: {}}, [path])
        add({**parent, path: {}}, list(parent))
        add(parent, [path])
        add({**parent, path: {}}, [path], newer={path: 12})
    add({"": {}}, ["node_modules/.bin", "node_modules/.cache"])
    add({}, ["node_modules/@org"])
    add({}, ["node_modules/@org"], newer={"node_modules/@org": 120})
    add({"packages/a": {}}, ["packages/a"])
    add({"packages/a": {}})
    add({"packages/a": {}, "packages/a/node_modules/x": {}}, ["packages/a/node_modules/x"])
    add({"packages/a": {}}, ["packages/a/node_modules/x"])
    add({"node_modules/.store/p@1/node_modules/p": {}}, ["node_modules/.store/p@1/node_modules/p"])
    add({"node_modules/.store/p@1/node_modules/p": {}})
    add({}, links={"node_modules/dangling": "missing"})
    add({"node_modules/a": {"link": True, "resolved": "packages/a"}}, links={"node_modules/a": "missing"})
    link = {"node_modules/a": {"link": True, "resolved": "packages/a"}, "packages/a": {}}
    links = {"node_modules/a": "packages/a"}
    add(link, ["packages/a"], links)
    add(link, ["packages/a"])
    add(link, ["packages/a"], links, {"packages/a": 100})
    add(link, ["packages/a"], links, {"packages/a/package.json": 100})
    add(link, ["packages/a/node_modules"], {**links, "packages/a/node_modules/self": "packages/a"})
    add({}, ["packages/a"], links)
    return cases


def check_hidden(npm, env, binary):
    with tempfile.TemporaryDirectory(prefix="hidden-", dir=npm.parent) as temp:
        root = Path(temp)
        cases = hidden_cases(root)
        before = snapshot(root)
        check_values(npm, env, binary, "lock", cases, ORACLE)
        if snapshot(root) != before:
            raise SystemExit("hidden lock check changed the fixture")
