"""Full npm config journeys using only isolated config files and a local prefix."""
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, check_cases, fixture, snapshot, worker_count
from check_registry_cli import pair
from check_trace import execute, normalize
from mock_registry import compare_results
from offline_pair import pair as offline_pair
from reference import BIN, isolated_env, reference_command
from test_ports import guard


TYPES = r"""
const { definitions } = require('@npmcli/config/lib/definitions')
const path = require('node:path')
const type = t => t === path ? 'path' : typeof t === 'function' ? t.name : t
const pairs = Object.entries(definitions).map(([k,v]) => [k,[].concat(v.type).map(type)])
console.log(JSON.stringify(pairs))
"""

SPECIAL = {
    "_auth": "test-only", "otp": "123456", "password": "test-only", "node-options": "--no-warnings",
    "cache": "../named-cache", "editor": "custom", "script-shell": "/bin/sh", "shell": "/bin/sh",
    "color": "always", "local-address": "127.0.0.1", "loglevel": "warn", "scope": "@fixture",
    "location": "project", "workspace": "child", "workspaces": "false", "tag": "next",
    "user-agent": "example/{npm-version} {node-version}", "cidr": "192.0.2.0/24",
    "package": "./child", "logs-max": "0", "userconfig": "../other/rc", "globalconfig": "../other/global",
    "cpu": "x64", "os": "linux", "registry": "https://example.invalid/test/",
    "before": "2024-02-29T12:34:56.000Z", "allow-scripts": "sample", "umask": "0022",
    "replace-registry-host": "never",
}


def sample(key, types):
    if key in SPECIAL:
        return SPECIAL[key]
    for tag, value in (("Boolean", "true"), ("URL", "https://example.invalid/"),
                       ("Number", "4"), ("path", "./testing"), ("String", "sample"),
                       ("Semver", "1.2.3")):
        if tag in types:
            return value
    return next(str(t) for t in types if t and t != "Array")


def entries(npm, env):
    data = json.loads(subprocess.check_output(
        guard([], ["node", "--no-global-search-paths", "-e", TYPES]), cwd=npm, env=env, timeout=30))
    if len(data) != 191 or len(dict(data)) != 191:
        raise AssertionError("incomplete config definitions")
    return [(key, sample(key, types)) for key, types in data]


def cycle(npm, binary, item, location, evidence):
    key, value = item
    commands = [
        ["config", "set", key + "=" + value, "--location=" + location],
        ["config", "get", key],
        ["config", "list", "--json"],
        ["prefix"],
        ["config", "delete", key, "--location=" + location],
        ["config", "list", "--json"],
    ]
    case = Case([], files={"project/package.json": '{"name":"sample","version":"1.2.3"}',
                           "home/.npmrc": "tag=base\n", "prefix/npmrc": "audit=false\n",
                           "project/.npmrc": "fund=false\n"})
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        base = Path(td) / "fixture"
        expected = []
        # Same writers, then each implementation reads and edits the other's file.
        for mode in range(4):
            base.mkdir()
            cwd, env = fixture(case, base, isolated_env)
            for step, args in enumerate(commands):
                original = (mode if mode < 2 else (mode + int(step != 0)) % 2) == 0
                cmd = reference_command(npm, args) if original else [binary]
                if key == "timing":
                    raw = evidence / f"{location}-{mode}-{step}"
                    observed = (*normalize(execute(cmd, args, cwd, env, raw)), [])
                else:
                    result = subprocess.run([*guard([], cmd), *args], cwd=cwd, env=env,
                                            stdin=subprocess.DEVNULL, capture_output=True, timeout=40)
                    observed = (result.returncode, result.stdout, result.stderr, snapshot(base), [])
                if mode == 0:
                    expected.append(observed)
                else:
                    compare_results(f"{location} {key} {mode} {step} {args}", expected[step], observed)
            shutil.rmtree(base)
        return tuple(x[0] for x in expected)


def option_changes():
    # config#flat walks the source objects in ascending precedence.
    for first, second, target, value in (
        ("save-exact=true", "save-prefix=~", "save-prefix", "save-exact=false"),
        ("otp=123456", "auth-type=web", "auth-type", "otp="),
        ("legacy-bundling=true", "install-strategy=hoisted", "install-strategy", "legacy-bundling=false"),
        ("global-style=true", "install-strategy=linked", "install-strategy", "global-style=false"),
        ("legacy-bundling=true", "global-style=true", "install-strategy", "install-strategy=hoisted"),
        ("global-style=true", "legacy-bundling=true", "install-strategy", "install-strategy=linked"),
    ):
        for lower, upper in (("", first), (first, second), (second, first),
                             ("", first + "\n" + second), ("", second + "\n" + first),
                             (first, value), (second, value), (first + "\n" + second, value),
                             (first, "include=dev\n" + value), ("", first + "\ninclude=dev"),
                             ("", "include=dev\n" + first)):
            for cmd in (["config", "get", target], ["config", "list", "--long"], ["config", "list", "--json"]):
                files = {"home/.npmrc": lower + "\n", "project/.npmrc": upper + "\n"}
                yield Case(cmd, files=files)
        for args in ((first,), (first, second), (second, first), (value,)):
            for cmd in (["config", "get", target], ["config", "list", "--long"], ["config", "list", "--json"]):
                yield Case([*cmd, *("--" + s for s in args)], files={"home/.npmrc": second + "\n"})


def option_installs():
    from check_ls import files
    from check_install_cli import sample as install_sample
    from check_install_registry import multiple
    from check_reify import install

    app, *_ = install_sample()
    for role, child, named in (
        ("legacy-bundling=true", "global-style=true", "install-strategy=hoisted"),
        ("global-style=true", "legacy-bundling=true", "install-strategy=hoisted"),
        ("install-strategy=shallow", "install-strategy=nested", "install-strategy=hoisted"),
        ("save-exact=true", "save-prefix=~", "save-exact=false"),
        ("save-prefix=~", "save-exact=true", "save-exact=false"),
    ):
        for lower, higher, cli in (
            (role, child, []), (role, named, []), (role, child, [named]), (role, "", [child]),
            ("", role + "\n" + child, []), ("", role + "\n" + named, []),
            ("", "", [role, child]), ("", "", [role, named]), (role, "", [child, named]),
        ):
            flags = " ".join("--" + word for word in [*cli, "maxsockets=1"])
            data = files({"": app})
            data.update({"home/.npmrc": lower + "\n", "project/.npmrc": higher + "\n"})
            yield install("i p " + flags, data), multiple("prod")


def file_forms(key):
    # @npmcli/config/lib/parse-field.js and npm#exec read the same value at
    # different points, before or after nopt has checked the command.
    return (f"[{key}]\nx=sample\n", f"{key}[]=true\n{key}[]=sample\n", f"{key}=not-a-choice\n")


def file_commands(key):
    return (["get", key], ["config", "list", "--json"], ["config", "set", "tag=next"], ["prefix"])


def file_options(keys):
    for key in keys:
        for form, args in product(file_forms(key), file_commands(key)):
            yield key, Case(args, files={"home/.npmrc": form})


SWITCHES = ("force", "global", "timing", "usage", "workspace", "workspaces")


def switch_options():
    for key in SWITCHES:
        forms = [f"{key}={value}\n" for value in ("true", "false", "null", "", "0", "undefined")]
        forms.extend((f"{key}[]=false\n", f"{key}[]=false\n{key}[]=true\n",
                      f"[{key}]\nlength=false\n", f"[{key}]\nlength=true\n"))
        for form, args in product(forms, file_commands(key)):
            yield key, Case(args, files={"project/.npmrc": form})
    for key in SWITCHES:
        flag = "--no-" + key if key != "workspace" else "--no-workspaces"
        for form, args in product(file_forms(key), file_commands(key)):
            yield key, Case([*args, flag], files={"home/.npmrc": form})

    for flag in ([], ["--no-workspaces"], ["--workspaces"]):
        for extra in ([], ["--usage"]):
            for args in file_commands("workspace"):
                yield "workspace", Case([*args, *flag, *extra], files={"home/.npmrc": "workspace=null\n"})


def timed_file_case(npm, binary, case, trace):
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "fixture"
        for index, cmd in enumerate((reference_command(npm, case.args), [binary])):
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            raw = trace / str(index)
            results.append(normalize(execute(cmd, case.args, cwd, env, raw)))
            shutil.rmtree(root)
    return results


def check_file_options(npm, binary, configs):
    known = {key for key, _ in configs}
    if not set(SWITCHES) <= known:
        raise AssertionError(set(SWITCHES) - known)
    cases = [*file_options(SWITCHES), *switch_options()]
    evidence = Path(tempfile.mkdtemp(prefix="config-files-", dir=BIN.parent))

    def compare(plan):
        i, (key, case) = plan
        if key == "timing":
            trace = evidence / str(i)
            trace.mkdir()
            a, b = timed_file_case(npm, binary, case, trace)
        else:
            a, b = offline_pair(npm, binary, isolated_env, case, i)
        compare_results(f"file option {i} {case}", (*a, []), (*b, []))
        return a[0]

    with ThreadPoolExecutor(worker_count()) as pool:
        statuses = Counter(pool.map(compare, enumerate(cases)))
    if len(cases) != 408 or statuses != {0: 298, 1: 110}:
        raise AssertionError(("file option exits", statuses))
    print(f"Config input types: {statuses} across {len(cases)} CLI pairs.")


def check_projection(npm, env, binary):
    check_cases("Source-dependent configuration", list(option_changes()), npm, binary, isolated_env)

    def compare(item):
        i, (case, route) = item
        a, b = pair("install_registry", (f"projection-{i}", (case, route)), npm, binary, isolated_env)
        compare_results(f"projected settings {i}: {case.args}", a, b)
        if a[0] != 0:
            raise AssertionError((case, a[:3]))
        pkg = json.loads(a[3]["project/package.json"][2])
        lock = json.loads(a[3]["project/package-lock.json"][2])
        return pkg["dependencies"]["p"], tuple(lock["packages"])

    with ThreadPoolExecutor(worker_count()) as pool:
        layouts = list(pool.map(compare, enumerate(option_installs())))
    if (len(layouts) != 45 or len({paths for _, paths in layouts}) != 3 or
            {spec for spec, _ in layouts} != {"1.0.0", "^1.0.0", "~1.0.0"}):
        raise AssertionError(("install strategy or save prefix coverage", layouts))
    print("Projected install settings: 45 CLI pairs, three layouts and three saved forms.")

    configs = entries(npm, env)
    check_file_options(npm, binary, configs)
    locations = ("user", "project", "global")
    evidence = Path(tempfile.mkdtemp(prefix="config-cycle-", dir=BIN.parent))

    def run(plan):
        location, entry = plan
        return cycle(npm, binary, entry, location, evidence)

    with ThreadPoolExecutor(worker_count()) as pool:
        statuses = Counter(pool.map(run, product(locations, configs)))
    expected = {(0, 0, 0, 0, 0, 0): 511, (1, 0, 0, 0, 0, 0): 51, (0, 1, 1, 1, 1, 1): 5,
                (0, 1, 0, 1, 0, 0): 3, (0, 1, 0, 0, 0, 0): 3}
    if statuses != expected:
        raise AssertionError(("config cycle exits", statuses))
    print("Config files: 191 keys, 3 sources, 4 writer/reader combinations and 6 steps per cycle.")
