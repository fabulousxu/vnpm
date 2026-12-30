"""Arborist's isolated-mode.js with a declared and an implicit workspace.

Exercise #initTree, #resolveLinks and #transplant in the same installation.
The order affects which version is hoisted and the contents of .store.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_archive import package_bytes
from check_cli import worker_count
from check_install_registry import integrity
from check_ls import files
from check_patch_cycle import observe_sequence
from check_reify import install
from mock_registry import Reply


def registry():
    docs, archives = {}, {}
    for name, versions in {
        "host": {"1.0.0": {}, "1.2.0": {}, "2.0.0": {}},
        "addon": {"1.0.0": {"peerDependencies": {"host": "^1.0.0"}},
                  "2.0.0": {"peerDependencies": {"host": "^2.0.0"}}},
        "layer": {"1.0.0": {"dependencies": {"host": "1", "addon": "1"}},
                  "1.1.0": {"dependencies": {"host": "2", "addon": "2"}}},
    }.items():
        entries = {}
        docs[name] = {"name": name, "dist-tags": {"latest": max(versions)}, "versions": entries}
        for version, extra in versions.items():
            pkg = {"name": name, "version": version, **extra}
            path = f"{name}/-/{name}-{version}.tgz"
            archives[path] = package_bytes(pkg)
            entries[version] = {**pkg, "dist": {
                "tarball": "{URL}" + path, "integrity": integrity(archives[path])}}

    def serve(base, method, path, headers, body):
        key = path.lstrip("/")
        if key in docs:
            return Reply(json.loads(json.dumps(docs[key]).replace("{URL}", base)))
        if key in archives:
            return Reply(archives[key])
        return Reply({"error": "not found"}, 404)

    return serve


def check_fresh(title, state, host, nested, stored):
    lock = json.loads(state["project/package-lock.json"][2])["packages"]
    hidden = json.loads(state["project/node_modules/.package-lock.json"][2])["packages"]
    if lock["node_modules/host"]["version"] != host:
        raise AssertionError((title, "wrong hoisted host", lock))
    for loc, version in nested.items():
        if lock[loc]["version"] != version:
            raise AssertionError((title, loc, lock[loc]))
    versions = []
    for loc, entry in hidden.items():
        if loc.startswith("node_modules/.store/") and "version" in entry:
            data = json.loads(state[f"project/{loc}/package.json"][2])
            if entry["version"] != data["version"]:
                raise AssertionError((title, loc, entry, data))
            versions.append(data["name"] + "@" + data["version"])
    if sorted(versions) != stored:
        raise AssertionError((title, versions, stored))


def check_linked_workspaces(npm, binary, isolated_env):
    serve = registry()
    cases = {
        "split": ({}, {"host": "^1"}, {"host": "2"}, "1.2.0",
                  {"pkg/b/node_modules/host": "2.0.0"}, ["host@1.2.0", "host@2.0.0"]),
        "peer2": ({"host": "1"}, {"host": "2", "addon": "2"}, {"host": "1"}, "1.2.0",
                  {"pkg/a/node_modules/host": "2.0.0"}, ["addon@2.0.0", "host@1.2.0", "host@2.0.0"]),
        "peer1": ({"host": "2"}, {"host": "1", "addon": "1"}, {"host": "1"}, "2.0.0",
                  {"pkg/a/node_modules/host": "1.2.0", "pkg/b/node_modules/host": "1.2.0"},
                  ["addon@1.0.0", "host@1.2.0", "host@2.0.0"]),
        "reuse": ({}, {"layer": "1.0.0"}, {"layer": "1"}, "1.2.0",
                  {"node_modules/layer": "1.0.0", "node_modules/addon": "1.0.0"},
                  ["addon@1.0.0", "host@1.2.0", "layer@1.0.0"]),
    }
    workflows = {"ci": ["install", "ci"], "repeat": ["install", "install", "update"],
                 "lock": ["install --package-lock-only", "ci"],
                 "select": ["install -w a", "install -w b", "install"]}
    flags = ["--json", "--ignore-scripts", "--no-audit", "--no-fund",
             "--maxsockets=1", "--install-strategy=linked"]

    def run(job):
        name, workflow = job
        deps, first, second, host, nested, stored = cases[name]
        title = f"linked-workspaces-{name}-{workflow}"
        initial = install("install", files({
            "": {"name": "app", "version": "1.0.0", "dependencies": {"a": "file:pkg/a", **deps},
                 "workspaces": ["pkg/*"]},
            "pkg/a": {"name": "a", "version": "1.0.0", "dependencies": first},
            "pkg/b": {"name": "b", "version": "1.0.0", "dependencies": second},
        }))
        steps = [(cmd, None) for cmd in workflows[workflow]]
        _, rows = observe_sequence(npm, binary, isolated_env, title, serve, initial, steps, flags)
        for i, row in enumerate(rows):
            if row[0]:
                raise AssertionError((title, steps[i], row[:3]))
        if steps[0][0] == "install":
            check_fresh(title, rows[0][3], host, nested, stored)
        return len(rows)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        count = sum(pool.map(run, product(cases, workflows)))
    print(f"Linked workspaces: {count} install, ci, update and selection steps match.")
