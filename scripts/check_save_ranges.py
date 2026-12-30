"""Save-time range checks in workspaces/arborist/lib/arborist/reify.js.

A dev dependency may also be declared as a peer or optional dependency.
Semver errors after extraction leave the packages but no metadata changes.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import worker_count
from check_install_registry import route
from check_ls import files
from check_patch_cycle import observe_sequence
from check_reify import install


SECONDARY = ("peerDependencies", "optionalDependencies")
FLAGS = ["--no-audit", "--ignore-scripts", "--maxsockets=1", "--json", "--no-fund"]
METADATA = ("project/package.json", "project/package-lock.json", "project/node_modules/.package-lock.json")
ALIAS = "install host@npm:plain@1"


def registry():
    replies = {}
    for name, version in [("host", "1.2.0"), ("plain", "1.0.0")]:
        replies[name] = route({"name": name, "version": version},
                              url="{URL}" + f"{name}/-/{name}-{version}.tgz")
    return lambda url, method, path, headers, body: replies[path.split("/")[1]](
        url, method, path, headers, body)


def project(key, value="^1"):
    root = {"name": "app", "version": "1.0.0", "devDependencies": {"host": "1"}, key: {"host": value}}
    return install("install", files({"": root}))


def rejected(title, before, row, token):
    status, stdout, stderr, state, _ = row
    message = "Invalid comparator: " + token
    if (status != 1 or json.loads(stdout)["error"]["summary"] != message
            or ("npm error " + message).encode() not in stderr):
        raise AssertionError((title, row[:3]))
    for path in METADATA:
        if before.get(path) != state.get(path):
            raise AssertionError((title, "metadata changed", path))


def check_save_ranges(npm, binary, isolated_env):
    serve = registry()

    def run(job):
        key, layout, option = job
        name = option.removeprefix("--") or "default"
        title = f"save-range-{key}-{layout}-{name}"
        if layout == "fresh":
            old = "^1 || beta" if option == "bad-old" else "^1"
            cmd, token = {
                "default": (ALIAS, "npm:plain@^1.0.0"),
                "bad-old": ("install host@1", "beta"),
                "save-dev": (ALIAS + " --save-dev", None),
                "lock": (ALIAS + " --package-lock-only", "npm:plain@^1.0.0"),
            }[option]
            before, rows = observe_sequence(npm, binary, isolated_env, title, serve,
                                            project(key, old), [(cmd, None)], FLAGS)
            if token is None:
                if rows[0][0]:
                    raise AssertionError((title, rows[0][:3]))
            else:
                rejected(title, before, rows[0], token)
                dest = "project/node_modules/host/package.json"
                if option == "lock":
                    if dest in rows[0][3]:
                        raise AssertionError((title, "materialized a lock-only package"))
                else:
                    expected = "plain" if option == "default" else "host"
                    if json.loads(rows[0][3][dest][2])["name"] != expected:
                        raise AssertionError((title, "lost materialized package"))
            return len(rows)

        flags = [*FLAGS, "--install-strategy=" + layout]
        steps = [(cmd, None) for cmd in ["install", (ALIAS + " " + option).strip(), "install", "ci"]]
        _, rows = observe_sequence(npm, binary, isolated_env, title, serve, project(key), steps, flags)
        if any(rows[i][0] for i in [0, 2, 3]) or not all(path in rows[0][3] for path in METADATA):
            raise AssertionError((title, "initial install or recovery failed", [r[:3] for r in rows]))
        if option in ("--no-save", "--dry-run"):
            if rows[1][0]:
                raise AssertionError((title, rows[1][:3]))
        else:
            token = "npm:plain@1.0.0" if option == "--save-exact" else "npm:plain@^1.0.0"
            rejected(title, rows[0][3], rows[1], token)
        return len(rows)

    fresh = product(SECONDARY, ["fresh"], ["default", "bad-old", "save-dev", "lock"])
    again = product(SECONDARY, ["hoisted", "linked", "nested"],
                    ["", "--package-lock-only", "--save-exact", "--no-save", "--dry-run"])
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        count = sum(pool.map(run, [*fresh, *again]))
    print(f"Save ranges: {count} steps match, including metadata preservation and recovery.")
