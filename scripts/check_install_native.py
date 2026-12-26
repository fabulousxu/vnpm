"""Install source policy, folder completion and late native script checks.

The numbers refer to the pinned test/lib/commands/install.js TAP preorder.
Only fixtures built here are served. A recording shell script stands in for
node-gyp so the test can count invocations without doing any native build.
"""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_archive import package_bytes
from check_cli import Case, fixture, snapshot, worker_count
from check_completion import candidate
from check_ls import files
from mock_registry import Registry, Reply, compare_results, run_cli
from reference import reference_command
from test_ports import guard


INSTALL = ["install", "--no-audit", "--no-fund", "--json"]
NAME = "native-addon"
TARGET = "project/node_modules/" + NAME
GLOBAL = "prefix/lib/node_modules/" + NAME
SHIM = "node_modules/.bin/node-gyp"
RECORD = '#!/bin/sh\nprintf "%s:%s\\n" "$1" "$npm_lifecycle_event" >> "$EVENT_FILE"\n'
EVENT = 'printf "%s\\n" "$npm_lifecycle_event" >> "$EVENT_FILE"'
OPTIONAL = {"name": "abbrev", "version": "1.0.0", "optionalDependencies": {"npm": "npm/npm"}}


def source_cases():
    # Default git policy, optional git dependency under a directory link,
    # and a single slash passed as the partial word to install.completion.
    yield 14, Case([*INSTALL, "npm/npm"])
    root = {"name": "@npmcli/test-package", "version": "1.0.0"}
    yield 18, Case([*INSTALL, "./abbrev", "--allow-git=root"], files=files({"": root, "abbrev": OPTIONAL}))
    yield 29, candidate(["npm", "install", "/"], files={"project/arborist/package.json": "{}",
                                                       "project/arborist.txt": "just a file",
                                                       "project/other-dir/a": "a"})


def native_case(number, *, observe_root=True):
    # With no hooks in registry metadata, the first evidence for the
    # implicit build is binding.gyp in the tarball. #37-40 deliberately
    # have an archive-only gypfile:false, like the upstream fixture.
    root = {"name": "project", "version": "1.0.0"}
    if observe_root:
        root["scripts"] = {event: EVENT for event in ("preinstall", "install", "postinstall")}
    if number in (38, 40):
        root["allowScripts"] = {NAME: True}
    if number == 34:
        root["optionalDependencies"] = {NAME: "1.0.0"}
    native = {"name": NAME, "version": "2.0.0" if number == 35 else "1.0.0"}
    if number >= 37:
        native["gypfile"] = False
    data = {SHIM: RECORD, "project/native/binding.gyp": "{}"}
    if 31 <= number <= 34:
        data["project/node_modules/keep.txt"] = "keep"
    if number == 35:
        root["dependencies"] = {NAME: "1.0.0"}
        data |= files({"node_modules/" + NAME: {"name": NAME, "version": "1.0.0"}})
        data[TARGET + "/old.txt"] = "keep"
        previous = {"version": "1.0.0", "resolved": "{URL}native-addon/-/native-addon-1.0.0.tgz"}
        lock = {"name": "project", "version": "1.0.0", "lockfileVersion": 3,
                "packages": {"": root, "node_modules/" + NAME: previous}}
        data["project/package-lock.json"] = json.dumps(lock)
    data |= files({"": root, "native": native})

    args = [*INSTALL, "--strict-allow-scripts"]
    if number != 34:
        args.append(NAME + "@2.0.0" if number == 35 else NAME)
    if number in (32, 39, 40):
        args.append("--install-strategy=linked")
    if number in (37, 38):
        args.append("--install-strategy=hoisted")
    # mock-npm.js starts the global case with an empty node_modules.
    if number == 33:
        args.append("--global")
    return Case(args, files=data, executable=(SHIM,), env={"EVENT_FILE": "{BASE}/events", "UV_THREADPOOL_SIZE": "1"},
                dirs=("prefix/lib/node_modules",) if number == 33 else ())


def registry(case):
    native = json.loads(case.files["project/native/package.json"])
    version = native["version"]
    tarball = package_bytes(native, extra={"package/binding.gyp": "{}"})
    path = f"native-addon/-/native-addon-{version}.tgz"

    def route(base, method, url, headers, body):
        if method == "GET" and url == "/" + NAME:
            metadata = {"name": NAME, "version": version, "dist": {"tarball": base + path}}
            return Reply({"name": NAME, "dist-tags": {"latest": version}, "versions": {version: metadata}})
        if method == "GET" and url == "/" + path:
            return Reply(tarball)
        return Reply({"error": "unexpected request"}, 404)
    return route


def prefix_cases():
    # A strict global preflight builds the ideal tree before reify can
    # create the root. Check the missing path before any package request.
    global_case = native_case(33)
    existing = replace(global_case, dirs=("prefix/lib",))
    yield "existing lib", existing, "blocked"
    empty = replace(global_case, dirs=())
    for extra in ([], ["--ignore-scripts"], ["--dry-run"], ["--package-lock-only"]):
        yield " ".join(["strict", *extra]), replace(empty, args=[*empty.args, *extra]), "missing"
    yield "strict update", replace(empty, args=["update", *empty.args[1:]]), "missing"
    yield "strict update depth", replace(empty, args=["update", *empty.args[1:], "--depth=1"]), "missing"
    for folder in ["./native", "./missing"]:
        args = [folder if v == NAME else v for v in empty.args]
        yield "strict " + folder, replace(empty, args=args), "missing"
    flags = ["--global", "--no-audit", "--offline", "--no-fund", "--json", "--strict-allow-scripts"]
    args = ["install", *flags, "--prefix=../absent/sub", "./native"]
    yield "missing parent", replace(empty, args=args), "nested"
    for extra in ([], ["--package-lock-only"]):
        args = ["update", *flags, "bogus@2", *extra]
        yield " ".join(["invalid update", *extra]), replace(empty, args=args), "invalid"
    ordinary = [v for v in empty.args if v != "--strict-allow-scripts"]
    yield "ordinary", replace(empty, args=ordinary), "unreviewed"
    yield "ignored", replace(empty, args=[*ordinary, "--ignore-scripts"]), "ignored"
    # With an existing root only strict mode resolves metadata before
    # rejecting the incompatible lock option. Neither mode fetches a tarball.
    for args, label in [(existing.args, "strict lock"), (ordinary, "ordinary lock")]:
        yield label, replace(existing, args=[*args, "--package-lock-only"]), "lock"


def validate(label, case, expected, base, obs):
    code, out, err, state, requests = obs.result()
    if label in (14, 18, 29):
        if label == 14:
            error = json.loads(out)["error"]
            ok = (code == 1 and error["code"] == "EALLOWGIT" and
                  error["detail"] == 'Refusing to fetch "github:npm/npm"')
        elif label == 18:
            ok = (code == 0 and state["project/node_modules/abbrev"] == ("link", "../abbrev") and
                  json.loads((base / "project/node_modules/abbrev/package.json").read_bytes()) == OPTIONAL and
                  "project/node_modules/npm" not in state and "project/abbrev/node_modules/npm" not in state)
        else:
            ok = code == 0 and out == err == b""
        if not ok or requests:
            raise AssertionError((label, code, out, err, requests))
        return

    event = state.get("events")
    calls = event[2] if event is not None else b""
    wanted = {"preinstall": b"preinstall\n", "approved": b"rebuild:install\n"}.get(expected, b"")
    if calls != wanted:
        raise AssertionError((label, calls, wanted))
    if "project/node_modules/keep.txt" in case.files and state["project/node_modules/keep.txt"][2] != b"keep":
        raise AssertionError((label, "unrelated file changed"))
    if expected in ("missing", "nested", "invalid", "lock"):
        error = json.loads(out).get("error", {})
        required = []
        if expected == "invalid":
            wanted = (1, "EUPDATEARGS", "Update arguments must only contain package names, eg:\n    npm update bogus")
        elif expected == "lock":
            wanted = (1, "ESHRINKWRAPGLOBAL", "cannot generate lockfile for global packages")
            if "--strict-allow-scripts" in case.args:
                required.append(("GET", "/" + NAME))
        else:
            path = base / ("absent" if expected == "nested" else "prefix/lib")
            wanted = (254, "ENOENT", f"ENOENT: no such file or directory, lstat '{path}'")
        if ((code, error.get("code"), error.get("summary")) != wanted or
                [(r[0], r[1]) for r in requests] != required):
            raise AssertionError((label, code, out, err, requests))
        return

    version = "2.0.0" if label == 35 else "1.0.0"
    paths = [("GET", "/" + NAME), ("GET", f"/native-addon/-/native-addon-{version}.tgz")]
    if [(r[0], r[1]) for r in requests] != paths:
        raise AssertionError((label, requests))
    target = GLOBAL if "--global" in case.args else TARGET
    if expected in ("blocked", "preinstall"):
        error = json.loads(out)["error"]
        script = f"native-addon@{version} (install: node-gyp rebuild)"
        if code != 1 or error["code"] != "ESTRICTALLOWSCRIPTS" or script not in error["summary"]:
            raise AssertionError((label, code, out, err))
        if label == 35:
            for path in ["project/package.json", "project/package-lock.json", TARGET + "/package.json",
                         TARGET + "/old.txt"]:
                if state[path][2] != case.files[path].encode():
                    raise AssertionError((label, path, "rollback did not restore the original bytes"))
            if TARGET + "/binding.gyp" in state:
                raise AssertionError("upgrade survived strict rejection")
        elif target in state:
            raise AssertionError((label, target, "install left a package or link behind"))
        return

    if expected not in ("approved", "unreviewed", "ignored"):
        raise AssertionError((label, expected))
    actual = (base / target).resolve()
    report = json.loads(out)
    if (code or report["added"] != 1 or not actual.is_relative_to(base) or
            (actual / "binding.gyp").read_bytes() != b"{}" or
            (actual / "package.json").read_bytes() != case.files["project/native/package.json"].encode()):
        raise AssertionError((label, code, out, err))
    if expected == "unreviewed" and report["unreviewedScripts"] != [
            {"name": NAME, "version": version, "path": str(actual), "scripts": {"install": "node-gyp rebuild"}}]:
        raise AssertionError((label, out))
    if expected in ("approved", "ignored") and "unreviewedScripts" in report:
        raise AssertionError((label, out))


def check_install_native(npm, binary, isolated_env):
    cases = [(i, case, "offline") for i, case in source_cases()]
    # Keep the original root manifest and also instrument the same
    # scenario with observable hooks. Only the bare install in #34 runs
    # the root preinstall, and never the later hooks after rejection.
    for i in (31, 32, 33, 34, 35, 37, 38, 39, 40):
        result = "approved" if i in (38, 40) else "blocked"
        cases.append((i, native_case(i, observe_root=False), result))
        cases.append((i, native_case(i), "preinstall" if i == 34 else result))
    cases.extend(prefix_cases())

    def compare(item):
        label, case, expected = item
        offline = expected == "offline"
        route = (lambda *_: Reply({}, 404)) if offline else registry(case)
        with Registry(route) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            base = Path(tmp) / "fixture"
            case = replace(case, files={k: v.replace("{URL}", server.url) for k, v in case.files.items()})
            ports = [] if offline else [server.server.server_port]
            before = None
            if expected in ("missing", "nested", "invalid", "lock"):
                base.mkdir()
                fixture(case, base, isolated_env)
                before = snapshot(base)
                shutil.rmtree(base)
            results = []
            for cmd in [reference_command(npm, case.args), [binary]]:
                obs = run_cli(server, base, case, guard(ports, cmd), isolated_env, offline, stdin=subprocess.DEVNULL)
                validate(label, case, expected, base, obs)
                if before is not None and obs.files != before:
                    raise AssertionError((label, "preflight changed files", before, obs.files))
                results.append(obs.result())
                shutil.rmtree(base)
            compare_results(f"install.js {label}", *results)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, cases))
    print(f"Install source policy and native scripts: {len(cases)} CLI pairs match.")
