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
from check_config_conflicts import conflict_inputs, conflict_order
from check_config_edits import deep_values, edit_levels, enum_definitions, enum_forms, file_levels
from check_config_edits import indexed_options, mutation_cases, nested_arrays, rechecked_lists, section_rows, slot_forms
from check_config_edits import numeric_arrays, numeric_expansion, spaced_options
from check_config_input import ca_order, ca_paths, input_cases, prefix_cases, prefix_sequence, source_cases
from check_config_paths import LOAD_FIELDS, check_verbose_paths, path_cases as load_path_cases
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


PATH_OPTIONS = ("edit-dir", "init-module", "init.module", "prefix", "provenance-file", "userconfig")
CHECKED = (*PATH_OPTIONS, "registry", "replace-registry-host")


def checked_options():
    # Path.validate checks the type before nopt resolves a string. Raw
    # array elements did not go through parse-field at load time.
    for key in PATH_OPTIONS:
        for value in ("~/folder", "../relative", "path/../a", "${HOME}/literal",
                      "false", "null", "word with space", '""'):
            for args in file_commands(key):
                yield key, Case(args, files={"home/.npmrc": f"{key}[]={value}\n"})
    for key, values in (("registry", ("https://EXAMPLE.invalid", "bad", "null", "false")),
                        ("replace-registry-host", ("never", "false", "null", "https://EXAMPLE.invalid"))):
        for value in values:
            for field in (key, key + "[]"):
                for args in file_commands(key):
                    yield key, Case(args, files={"home/.npmrc": f"{field}={value}\n"}, env={"TZ": "UTC"})
    for key in CHECKED:
        for path in ("project/.npmrc", "prefix/npmrc"):
            for args in file_commands(key):
                yield key, Case(args, files={path: f"[{key}]\nx=sample\n"})


def checked_dates():
    # parse-field makes a Date for a scalar and preserves arrays.
    # nopt separately parses the array members during validation.
    for value in ("not-a-date", "2024-11-03", "Jan 1, 1970", "null", "true",
                  "2024-01-03T01:00Z", "-000001-01-02T00:00:00Z"):
        for field in ("before", "before[]"):
            for args in file_commands("before"):
                yield "before", Case(args, files={"home/.npmrc": f"{field}={value}\n"}, env={"TZ": "UTC"})
    for path in ("project/.npmrc", "prefix/npmrc"):
        for args in file_commands("before"):
            yield "before", Case(args, files={path: "[before]\nx=sample\n"})
    for value in ("not-a-date", "June 31 2024", "2025-12-31", "2025-13-43", "unix"):
        for args in file_commands("before"):
            yield "before", Case(args, env={"npm_config_before": value, "TZ": "UTC"})
        yield "before", Case(["config", "set", "before=" + value], env={"TZ": "UTC"})
    for tz in ("UTC", "America/New_York", "Asia/Kathmandu"):
        for values in (("2024-03-10T02:30", "bad", "2020-12-01"), ("2024-11-03T01:30",),
                       ("-000001-01-02T00:00:00Z", "0000-01-01"), ("null", "false"),
                       ("   Jan 1, 1970   ", "2024-01-03T01:00Z"), ("2024-02-29", "2024-02-29"),
                       ("13", '"   invalid    "'), ("null", "2024-02-29", "true")):
            form = "".join(f"before[]={value}\n" for value in values)
            for args in (*file_commands("before"), ["config", "get", "before"],
                         ["get", "before", "tag", "before"], ["get"], ["config", "list"]):
                yield "before", Case(args, files={"home/.npmrc": form}, env={"TZ": tz})
        for value in ("13", "2025-13-43", "-000001-01-02T00:00:00Z", "0000-01-01T00:00:00Z"):
            for args in (["config", "get", "before"], ["get", "before", "tag"], ["config", "list"]):
                yield "before", Case(args, files={"home/.npmrc": f"before={value}\n"}, env={"TZ": tz})
    for zone in ("UTC", "America/New_York"):
        env = {"TZ": zone}
        for raw in ("before=not-a-date\n", "before[]=nope\nbefore[]=Jun 1, 2024\n",
                    "before[]=2024-11-03T01:30\nbefore[]=null\nbefore[]=2024-01-03T01:00Z\n",
                    "before[]=-000001-01-02T00:00:00Z\nbefore[]=2020-01-01\n"):
            for args in (["config", "set", "before=2024-01-01", "tag=new"],
                         ["config", "set", "before=bad", "tag=new"],
                         ["config", "set", "tag=old", "before=bad"],
                         ["config", "set", "tag=one", "tag=two"],
                         ["config", "delete", "before"],
                         ["config", "get", "before", "tag", "before"],
                         ["get", "before", "--before=2020-01-01"],
                         ["get", "before"]):
                yield "before", Case(args, files={"home/.npmrc": raw, "prefix/npmrc": "before=2000-01-01\n"},
                                     env=env)
    for count in (1, 64, 257):
        raw = "before[]=2024-02-29\n" * count
        yield "before", Case(["get", "before"], files={"project/.npmrc": raw}, env={"TZ": "UTC"})


FLAT_FIELDS = ("cache", "cache-max", "cache-min", "cafile", "editor", "lockfile-version", "loglevel",
               "min-release-age", "min-release-age-exclude", "node-gyp", "node-options", "searchexclude")


def setup_fields(fields):
    for key in fields:
        for path in ("home/.npmrc", "project/.npmrc", "prefix/npmrc"):
            for form in (f"{key}=true\n", f"{key}=false\n", f"{key}=null\n",
                         f"{key}[]=sample\n", f"[{key}]\nx=sample\n"):
                for args in (["prefix"], ["--version", "--json"], ["config", "list", "--json"],
                             ["config", "set", "tag=sample"]):
                    yield key, Case(args, files={path: form})


def setup_priority():
    # Error precedence within and across layers, including early version exits.
    pairs = [
        ("cache", "cache-max"), ("editor", "cache"), ("cache", "loglevel"),
        ("min-release-age", "user-agent"), ("min-release-age", "before"),
        ("node-options", "loglevel"), ("scope", "loglevel"), ("searchexclude", "omit"),
        ("lockfile-version", "user-agent"), ("cache", "cafile"), ("cache", "scope"),
        ("min-release-age-exclude", "loglevel"), ("workspaces", "user-agent"),
    ]
    for a, b in pairs:
        for left, right in ((a,b), (b,a)):
            first, second = f"[{left}]\nx=sample\n", f"[{right}]\nx=other\n"
            for files in ({"home/.npmrc": first + second},
                          {"home/.npmrc": first, "project/.npmrc": second},
                          {"home/.npmrc": first, "project/.npmrc": f"{left}=sample\n"}):
                for args in (["--version","--json"],["config","list","--json"]):
                    yield left, Case(args, files=files)
    for value in ("0", "1", "7"):
        for args in (["prefix"], ["config", "list", "--json"], ["--version", "--json"]):
            yield "min-release-age", Case(args, files={"home/.npmrc": f"before=2020-01-01\n[min-release-age]\nx={value}\n"})


def check_option_group(npm, binary, label, cases, expected):
    evidence = Path(tempfile.mkdtemp(prefix="config-files-", dir=BIN.parent))

    def compare(plan):
        i, (key, case) = plan
        if key == "timing":
            trace = evidence / str(i)
            trace.mkdir()
            a, b = timed_file_case(npm, binary, case, trace)
        else:
            a, b = offline_pair(npm, binary, isolated_env, case, i)
        compare_results(f"{label} {i} {case}", (*a, []), (*b, []))
        return a[0]

    with ThreadPoolExecutor(worker_count()) as pool:
        statuses = Counter(pool.map(compare, enumerate(cases)))
    if statuses != expected or len(cases) != sum(expected.values()):
        raise AssertionError((label, "file option exits", statuses))
    print(f"{label}: {statuses} across {len(cases)} CLI pairs.")


def check_sources(npm, binary, configs):
    check_option_group(npm, binary, "Nested array elements and section origins",
                       list(nested_arrays()), {0: 496, 1: 272})
    indexed = list(indexed_options(configs))
    if Counter(k for k, _ in indexed) != Counter({k: 20 for k, _ in configs}):
        raise AssertionError("incomplete array and section coverage")
    routed = [("timing" if key == "logs-max" else key, case) for key, case in indexed]
    check_option_group(npm, binary, "Configuration array definitions", routed, {0: 2923, 1: 897})
    check_option_group(npm, binary, "Configuration sections and array slots",
                       [*mutation_cases(), *section_rows(), *slot_forms()], {0: 1251, 1: 769})
    check_option_group(npm, binary, "Repeated validation of edited lists",
                       list(rechecked_lists()), {0: 240, 1: 90})
    check_option_group(npm, binary, "Optional file reads and error priority", [*ca_paths(), *ca_order()],
                       {0: 124, 1: 36, 216: 49, 220: 25, 235: 135, 236: 37})
    check_option_group(npm, binary, "Declared and effective exclusive options",
                       [*conflict_inputs(), *conflict_order()], {0: 506, 1: 502})
    check_option_group(npm, binary, "Project prefix and load order",
                       [*prefix_cases(), *prefix_sequence()], {0: 614, 1: 30})
    for source, expected in (("env", {0: 5049, 1: 133, 235: 2}), ("cli", {0: 5102, 1: 78, 235: 4})):
        plans = list(source_cases(configs, source))
        counts = Counter(key for key, _ in plans)
        if len(counts) != 191 or set(counts.values()) != {26, 28}:
            raise AssertionError((source, "option coverage", counts))
        # These two inputs can create timestamped logs. Use the existing
        # trace comparison and retain the raw streams and old/new files.
        routed = [("timing" if key == "logs-max" else key, case) for key, case in plans]
        check_option_group(npm, binary, f"Config values from {source}", routed, expected)


def check_file_options(npm, binary, configs):
    known = {key for key, _ in configs}
    special = (*SWITCHES, *CHECKED, "before", *FLAT_FIELDS, *LOAD_FIELDS)
    selected = set(special)
    if not selected <= known:
        raise AssertionError(selected - known)
    remaining = tuple(key for key, _ in configs if key not in selected)
    groups = (SWITCHES, CHECKED, ("before",), FLAT_FIELDS, LOAD_FIELDS, remaining)
    coverage = Counter(key for group in groups for key, _ in file_options(group))
    if len(known) != 191 or len(remaining) != 162 or coverage != Counter(dict.fromkeys(known, 12)):
        raise AssertionError(("file type matrix", len(known), len(remaining), coverage))
    check_option_group(npm, binary, "Config switches", [*file_options(SWITCHES), *switch_options()],
                       {0: 298, 1: 110})
    check_option_group(npm, binary, "Config path and URL validation",
                       [*file_options(CHECKED), *checked_options()], {0: 386, 1: 30})
    check_option_group(npm, binary, "Config date values", [*file_options(("before",)), *checked_dates()],
                       {0: 389, 1: 7})
    check_option_group(npm, binary, "Config setup and priority",
                       [*file_options(FLAT_FIELDS), *setup_fields(FLAT_FIELDS), *setup_priority()],
                       {0: 465, 1: 564})
    check_option_group(npm, binary, "Config loading and log directories",
                       [*file_options(LOAD_FIELDS), *setup_fields(LOAD_FIELDS), *load_path_cases()],
                       {0: 471, 1: 521})
    check_verbose_paths(npm, binary, timed_file_case)
    check_option_group(npm, binary, "Additional config file types",
                       list(file_options(remaining)), {0: 1724, 1: 220})
    print("Config input coverage: 191 definitions, three file forms and four commands per key.")
    check_option_group(npm, binary, "Environment lists, aliases and name expansion",
                       list(input_cases()), {0: 1423, 1: 117})
    check_sources(npm, binary, configs)


def check_numeric_inputs(npm, binary, configs):
    numeric = ("depth", "fetch-retries", "which", "cache-max", "min-release-age", "umask")
    check_option_group(npm, binary, "Numeric and permission array members",
                       list(numeric_arrays(numeric)), {0: 792})
    check_option_group(npm, binary, "Single expansion for numeric fields",
                       list(numeric_expansion()), {0: 176})
    spaced = list(spaced_options(configs))
    if len(configs) != 191 or Counter(k for k, _ in spaced) != Counter({k: 16 for k, _ in configs}):
        raise AssertionError("incomplete array whitespace coverage")
    timed = ("loglevel", "timing", "logs-max")
    routed = [("timing" if key in timed else key, case) for key, case in spaced]
    check_option_group(npm, binary, "Whitespace in array members", routed, {0: 2882, 1: 174})


def check_enum_inputs(npm, env, binary):
    definitions, addresses = enum_definitions(npm, env)
    fixed = [*enum_forms(definitions), *deep_values(), *edit_levels()]
    # The trace oracle keeps the original streams and checks the run-id
    # timestamp against the measured invocation before comparing the bytes.
    timed = ("loglevel", "timing", "logs-max")
    routed = [("timing" if key in timed else key, case) for key, case in fixed]
    check_option_group(npm, binary, "Enumerations, numeric arrays and display levels",
                       routed, {0: 1573, 1: 95})
    check_option_group(npm, binary, "Config edits with debug and timing files",
                       list(file_levels()), {0: 60})
    dynamic = list(enum_forms({"local-address": [*addresses, "invalid-address"]}))
    check_option_group(npm, binary, "Local address literals", dynamic, {0: 12 * (1 + len(addresses))})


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
    check_enum_inputs(npm, env, binary)
    check_numeric_inputs(npm, binary, configs)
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
