"""Local directory regressions for workspaces/arborist/lib/diff.js
(allChildren, getChildren), arborist/reify.js (retireShallowNodes) and
test/lib/commands/{install,ci,rebuild}.js. All inputs live in one fixture.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
import os
from pathlib import Path
import tempfile

from check_cli import fixture, snapshot, worker_count
from check_install_cli import dry, pair as preview, with_lock
from check_ls import files
from check_reify import install, pair as writable


def layout(name="other", target="node_modules/foo", *, leaf="foo", lock="root",
           prior=None, extra=None, version=3):
    app = {"name": "app", "version": "1.0.0", "dependencies": {name: "file:" + target}}
    package = {"name": leaf, "version": "2.0.0"}
    slot = "node_modules/" + name
    packages, links = {"": app, target: package}, {}
    if prior == "installed":
        packages[slot] = {"name": name, "version": "1.2.3"}
    if prior == "linked":
        links["project/" + slot] = os.path.relpath(target, os.path.dirname(slot))
    if extra:
        packages[extra] = {"name": extra.split("/")[-1], "version": "3.0.0"}
    rows = {"": app}
    if lock in ("target", "both", "required", "dependency"):
        rows[target] = package
    if lock in ("both", "required"):
        rows[slot] = {"link": True, "resolved": target}
    if lock in ("required", "dependency"):
        app["dependencies"][leaf] = "2.0.0"
    if lock == "stale":
        rows[slot] = {"version": "0.0.1", "resolved": f"https://registry.npmjs.org/{name}/-/{name}-0.0.1.tgz"}
    data = files(packages)
    data[f"project/{target}/marker"] = "original"
    if lock != "none":
        data = with_lock(data, {"lockfileVersion": version, "requires": True, "packages": rows})
    return {"files": data, "links": links}


def command(args, data, write):
    method = install if write else dry
    return method(args + " --offline --no-fund", data["files"], links=data["links"])


def alias_layouts():
    # A slot already registered as a regular child keeps its name. A newly
    # attached target can have the alias name and be a filesystem child only.
    for lock in ("none", "root", "stale", "target", "both", "required"):
        remove = lock in ("root", "stale")
        yield layout(lock=lock), (1, int(remove), 0), not remove
    yield layout(prior="installed"), (0, 1, 1), False
    yield layout(prior="linked"), (0, 1, 0), False
    yield layout(prior="linked", lock="both"), (0, 0, 0), True
    yield layout(extra="node_modules/foo/node_modules/baby"), (1, 2, 0), False
    yield layout(extra="node_modules/unused"), (1, 2, 0), False
    yield layout(target="node_modules/owner/node_modules/foo", extra="node_modules/owner"), (1, 2, 0), False
    yield layout(target="node_modules/other/node_modules/foo", prior="installed"), (0, 1, 1), False
    yield layout(target="member/node_modules/foo"), (1, 0, 0), True
    yield layout(target="src/foo"), (1, 0, 0), True
    yield layout(name="@scope/other", target="node_modules/@scope/foo", leaf="@scope/foo"), (1, 1, 0), False
    yield layout(leaf="other"), (1, 1, 0), False


def copies():
    # Retiring the parent hides its subtree from extraction. Removing a
    # sibling, including one with the same name prefix, leaves it readable.
    yield layout(target="node_modules/owner/node_modules/foo", extra="node_modules/owner"), (1, 2, 0), True
    yield layout(target="node_modules/other/node_modules/foo", prior="installed"), (0, 1, 1), True
    yield layout(target="member/node_modules/foo"), (1, 0, 0), False
    yield layout(target="src/foo", extra="node_modules/foo"), (1, 1, 0), False
    yield layout(target="node_modules/foo-more", leaf="foo-more", lock="dependency",
                 extra="node_modules/foo"), (1, 1, 0), False
    for lock in ("none", "target"):
        yield layout(lock=lock), (1, 1, 0), True


def cases():
    # Each case independently pins the exit status, visible counts (when
    # available) and whether the source marker must remain on disk.
    for data, counts, keep in alias_layouts():
        for write in (False, True):
            yield command("install", data, write), 0, counts, keep or not write
    for task, write in product(("prune", "update", "dedupe"), (False, True)):
        yield command(task, layout(), write), 0, (1, 1, 0), not write
    for task, write in product(("rebuild", "rebuild other", "ci"), (False, True)):
        yield command(task, layout(), write), int(task == "ci"), None, True
    for data, counts, retired in copies():
        yield command("install --install-links", data, False), 0, counts, True
        copy = command("install --install-links", data, True)
        yield copy, 254 if retired else 0, None if retired else counts, True
    for version in (2, 3, 4):
        yield command("install --install-links", layout(version=version), True), 254, None, True
        data = layout(version=version, target="src/foo")
        yield command("install --install-links", data, True), 0, (1, 0, 0), True
    for lock in ("none", "root", "target"):
        data = layout(lock=lock)
        yield command("install --allow-directory=none", data, True), 1, None, True
        yield command("install --package-lock-only", data, True), 0, (0, 0, 0), True
        yield command("install --no-save", data, True), 0, (1, int(lock == "root"), 0), lock != "root"
    for name in ("foo", "@scope/foo"):
        path = "node_modules/" + name
        for lock in ("none", "root", "stale", "target"):
            data = layout(name, path, leaf=name, lock=lock)
            yield command("install", data, True), 254, None, True
        data = layout(name, path, leaf=name)
        yield command("install", data, False), 0, (0, 0, 1), True
        for flag in ("--install-links", "--force"):
            yield command("install " + flag, data, True), 254, None, True
        yield command("install --allow-directory=none", data, True), 1, None, True
        yield command("install --package-lock-only", data, True), 0, (0, 0, 0), True
        # Arborist retains the ordinary node with resolved=file:foo. If
        # present, the directory at that spec is packed and extracted.
        alternate = layout(name, path, leaf=name, extra="foo")
        alternate["files"]["project/foo/alternate"] = "copy"
        yield command("install", alternate, True), 0, (0, 0, 1), False


def check_install_aliases(npm, binary, isolated_env):
    scenarios = list(cases())

    def compare(item):
        i, (case, code, counts, keep) = item
        method = preview if "--dry-run" in case.args else writable
        expected, actual = method(npm, binary, isolated_env, case, f"install-alias-{i}")
        if expected != actual or expected[0] != code:
            raise AssertionError((i, case, expected, actual))
        _, out, err, after = actual
        marker, = (key for key in case.files if key.endswith("/marker"))
        if (marker in after) != keep:
            raise AssertionError((i, case, "unexpected source retirement", marker, after))
        if counts is not None:
            result = json.loads(out)
            if tuple(result[k] for k in ("added", "removed", "changed")) != counts:
                raise AssertionError((i, case, counts, result))
        if code or case.args.startswith("rebuild"):
            with tempfile.TemporaryDirectory(dir=npm.parent) as root:
                fixture(case, Path(root), isolated_env)
                if snapshot(Path(root)) != after:
                    raise AssertionError((i, case, "expected unchanged fixture", after))
        if code == 254 and (b"npm error code ENOENT" not in err or err.count(b"npm warn tarball ") != 2):
            raise AssertionError((i, case, "expected two directory fetch attempts", err))
        if method is writable and not code and "--install-links" in case.args:
            if after["project/node_modules/other/marker"][-1] != b"original":
                raise AssertionError((i, case, "directory was not copied", after))
        if "project/foo/alternate" in case.files:
            directory = marker.removesuffix("/marker")
            if after[directory] != ("dir",) or after[directory + "/alternate"][-1] != b"copy":
                raise AssertionError((i, case, "self-link must become a real directory", after))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(scenarios)))
    print(f"Local directory aliases: {len(scenarios)} CLI pairs match (exit, streams, counts and files).")
