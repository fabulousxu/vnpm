"""test/lib/commands/run.js, 'non-default env script', plus package-envs.js.

Use a fixture-owned script interpreter to observe insertion order before a
shell can rehash variables or discard names that are not shell identifiers.
"""
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import json

from check_cli import Case, worker_count
from check_pkg import project
from offline_pair import pair


READER = """#!/usr/bin/env node
console.log(JSON.stringify(Object.entries(process.env).filter(([k]) =>
  k.startsWith("npm_package_") || k.startsWith("npm_lifecycle_") || /^path$/i.test(k))))
"""
SCRIPT = "node ./reader"
INHERIT = {"npm_package_config_x_y": "inherited", "npm_package_config_z": "extra"}
PATHS = {"Path": "/first:/first::/second:", "pAtH": "/second:/third::/third",
         "path": "/fourth:/first"}
OLD = {"npm_lifecycle_script": "outer", "npm_package_version": "old",
       "npm_package_json": "caller", "npm_package_config_x_0": "old",
       "npm_package_name": "outer", "npm_lifecycle_event": "outer"}


def packages():
    yield {"config": {"x_y": "u", "x": {"y": "v"}}}
    yield {"config": {"x": {"y": "v"}, "x_y": "u"}}
    yield {"config": {"x_0": "val", "x": [False, True, None, 123, -0.0]}}
    yield {"config": [{"f": False}, None, ["a", True, False, "b"]]}
    yield {"config": {"nested": {"a b": "a", "x-y": "b", "æ": "c", "a.z": "d"},
                      "": "q", "list": [42]}}
    yield {"config": {"z": "first", "10": 1, "01": 2, "2": "v", "4294967295": 3}}
    yield {"config": {"x": [], "y": {}, "z": "\nfirst\nsecond", "a": "😀"}}
    yield {"config": {"a_b_c": False, "a_b": {"c": None}, "a": {"b_c": ["last"]}}}
    yield {"config": {"x": 0.000001, "y": 1e-7, "z": 1.25}}
    yield {"config": True}
    yield {"config": "hello"}
    yield {"config": None}
    yield {"engines": {"node": "*", "npm": ">=1", "additional": ["v1", False, None]}}
    yield {"bin": {"foo": "./x", "a": "foo", "@s/name": "//foo"}}
    yield {"bin": ["foo", "bar"]}
    yield {"name": "@s/xyz", "bin": "cli.js"}
    yield {"config": {f"k_{i}": str(i) for i in range(48)}}
    yield {"config": {"x": [{"k": ["v", None]}, "y"]}, "description": "not exported",
           "dependencies": {"not-exported": "*"}}


def cases():
    for extra in packages():
        for mode, flags in (("raw", " --script-shell=./reader"),
                            ("sh", ""), ("bash", " --script-shell=/bin/bash")):
            for event, env in (("show", INHERIT), ("test", {**INHERIT, **PATHS}),
                               ("env", {**OLD, **INHERIT, **PATHS})):
                pkg = {"name": "app", "version": "1.2.3", "config": {"x": [1, False]},
                       "scripts": {event: SCRIPT}, **extra}
                yield mode, event, Case("run " + event + " --silent --offline" + flags,
                                        files={**project(pkg), "project/reader": READER},
                                        executable=("project/reader",), env=env)


def check_package_environment(npm, binary, isolated_env):
    def one(job):
        i, (mode, event, case) = job
        a, b = pair(npm, binary, isolated_env, case, "package-env-" + str(i))
        if a != b or a[0] != 0:
            raise AssertionError(("package environment", i, case.args, a[:3], b[:3], a[3] != b[3]))
        rows = json.loads(a[1])
        actual = dict(rows)
        if (len(actual) != len(rows) or actual["npm_lifecycle_event"] != event or
                actual["npm_lifecycle_script"] != SCRIPT or actual["npm_package_version"] != "1.2.3" or
                not actual["npm_package_json"].endswith("/project/package.json") or
                any(k.startswith(("npm_package_scripts", "npm_package_dependencies",
                                  "npm_package_description")) for k in actual)):
            raise AssertionError(("unexpected or incomplete recording", i, rows))
        return mode

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = Counter(pool.map(one, enumerate(cases())))
    if counts != {"raw": 54, "bash": 54, "sh": 54}:
        raise AssertionError(counts)
    print("Lifecycle package environment:", dict(counts), "exact including key order and PATH aliases")


# run.js forwards the CLI's node-gyp path. Package keys which happen to
# spell lifecycle variables must remain inside the package namespace.
FIELDS = ("NODE_ENV", "npm_lifecycle_event", "npm_lifecycle_script", "npm_package_json",
          "npm_config_node_gyp", "PATH")
PROBE = """#!/usr/bin/env node
const keys = %s
const picked = [...keys, ...keys.map(k => "npm_package_config_" + k),
  "npm_package_config_nested_0_k", "npm_package_extra_NODE_ENV"]
console.log(JSON.stringify(picked.map(k => process.env[k] ?? null)))
""" % json.dumps(FIELDS)


def boundaries():
    shadow = {k: "inner-" + k for k in FIELDS}
    for level in (None, "", "test", "production"):
        for flags in ("", " --omit=dev", " --omit=dev --include=dev"):
            for gyp in ("", " --node-gyp=custom"):
                for nested in (True, False):
                    a, b = {"nested": [{"k": "from-array"}]}, {"nested_0_k": "from-key"}
                    merged = {**b, **a} if nested else {**a, **b}
                    pkg = {"name": "demo", "version": "1.0.0", "config": {**shadow, **merged},
                           "extra": shadow, "scripts": {"test": SCRIPT}}
                    case = Case("run test --silent --offline --script-shell=./reader" + flags + gyp,
                                files={**project(pkg), "project/reader": PROBE},
                                executable=("project/reader",), env={"NODE_ENV": level})
                    yield case, level, flags, gyp, nested


def check_package_boundaries(npm, binary, isolated_env):
    def one(job):
        i, (case, level, flags, gyp, nested) = job
        a, b = pair(npm, binary, isolated_env, case, "package-leaves-" + str(i))
        if a != b or a[0] != 0:
            raise AssertionError(("package leaves", i, case.args, a[:3], b[:3], a[3] != b[3]))
        rows = json.loads(a[1])
        expected = "production" if flags == " --omit=dev" else level
        # @npmcli/config defines node-gyp as a path. parse-field.js resolves
        # relative CLI values against the process working directory.
        cwd = rows[3].removesuffix("/package.json")
        expected_gyp = cwd + "/custom" if gyp else str(npm / "node_modules/node-gyp/bin/node-gyp.js")
        if (rows[:3] != [expected, "test", SCRIPT] or not rows[3].endswith("/project/package.json") or
                rows[4] != expected_gyp or not rows[5].startswith(cwd + "/node_modules/.bin:") or
                rows[6:] != [*("inner-" + k for k in FIELDS), "from-array" if nested else "from-key", None]):
            raise AssertionError(("package separation", i, level, flags, gyp, nested, rows))
        return 1

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        count = sum(pool.map(one, enumerate(boundaries())))
    if count != 48:
        raise AssertionError(count)
    print(f"Lifecycle package namespace: {count} exact with node-gyp and NODE_ENV checks")
