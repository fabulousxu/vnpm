"""Directory links, lock-only orphans and workspaces in test/lib/commands/install.js.

Numbers follow the file-local TAP preorder in root_ledger.py. Each side
uses one project for install and its subsequent install-scripts query.
All package data and lifecycle commands here are local fixtures.
"""
from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
import gzip
from itertools import product
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from check_archive import package_bytes
from check_audit_bulk import BULK
from check_cli import Case, fixture, snapshot, worker_count
from check_install_cli import checked_time
from check_ls import files
from mock_registry import Registry, Reply, compare_results
from reference import BIN, reference_command
from test_ports import guard


INSTALL = ["install", "--no-audit", "--no-fund"]
EVENT = 'printf "%s\\n" "$npm_lifecycle_event" >> events'
PREINSTALL = EVENT + '; printf "preinstall failed\\n" >&2; exit 1'
ABBREV = {"name": "abbrev", "version": "1.0.0"}
MANIFEST = json.dumps(ABBREV)
INDEX = 'module.exports = "hello world"'
TARBALL = "abbrev/-/abbrev-1.0.0.tgz"
ORPHAN = "app/node_modules/abbrev/node_modules/orphan"


def local_cases():
    # "a failing preinstall prevents reify" and
    # "allow-directory=root permits top-level directory dependency"
    base = {"name": "@npmcli/test-package", "version": "1.0.0"}
    root = dict(base, dependencies={"abbrev": "^1.0.0"},
                scripts={"preinstall": PREINSTALL, "postinstall": EVENT})
    yield 6, Case([*INSTALL, "--json"], files=files({"": root, "abbrev": ABBREV}) |
                  {"project/abbrev/test": "test file"})
    root = dict(base, dependencies={"dir-dep": "file:./dir-dep"})
    child = {"name": "dir-dep", "version": "1.0.0"}
    yield 17, Case([*INSTALL, "--allow-directory=root", "--json"], files=files({"": root, "dir-dep": child}))

    # "install with an extraneous local link". The event file counts
    # actual invocations, including any unintended duplicate rebuild.
    data = files({"": {"name": "host", "version": "1.0.0"},
                  "foo": {"name": "foo", "version": "1.0.0", "scripts": {"install": EVENT}}})
    for number, flags in [
        (45, ["--no-package-lock", "--strict-allow-scripts"]),
        (46, ["--no-package-lock"]),
        (47, ["--no-package-lock", "--json"]),
        (48, ["--no-package-lock", "--strict-allow-scripts", "--dangerously-allow-all-scripts"]),
        (49, ["--strict-allow-scripts"]),
    ]:
        yield number, Case([*INSTALL, *flags], files=data, links={"project/node_modules/foo": "../foo"})


def orphan_case(workspace=True, denied=False, strict=True, as_json=False, required=False):
    # test/fixtures/allow-scripts-orphan.js and workspaceMock in mock-npm.js.
    # The intermediate app/node_modules/abbrev entry is deliberately absent.
    base = {"name": "workspace-root", "version": "1.0.0"}
    root = dict(base, workspaces=["app"]) if workspace else dict(base, dependencies={"app": "file:app"})
    app = {"name": "app", "version": "1.0.0", "dependencies": {"abbrev": "1.0.0"}}
    packages = {
        "": root.copy(),
        "node_modules/abbrev": {"version": "1.0.0", "resolved": "{URL}" + TARBALL},
        "node_modules/app": {"resolved": "app", "link": True},
        "app": {"version": "1.0.0", "dependencies": app["dependencies"]},
        ORPHAN: {"version": "1.0.0", "resolved": "{URL}orphan/-/orphan-1.0.0.tgz",
                 "hasInstallScript": True, "extraneous": True},
    }
    if denied:
        root["allowScripts"] = {"orphan": False}
    if required:
        packages["node_modules/abbrev"]["hasInstallScript"] = True
    lock = dict(base, lockfileVersion=3, requires=True, packages=packages)
    data = files({"": root, "app": app}) | {
        "project/package-lock.json": json.dumps(lock), "project/app/index.js": INDEX,
        "project/tarballs/abbrev@1.0.0/package.json": MANIFEST,
        "project/tarballs/abbrev@1.0.0/index.js": INDEX,
    }
    flags = ["--strict-allow-scripts"] if strict else []
    if as_json:
        flags.append("--json")
    return Case([*INSTALL, *flags], files=data, dirs=("project/app/node_modules",))


def orphan_cases():
    # "install with lockfile-only orphans"
    for number, opts in enumerate(product((True, False), (False, True), (False, True)), 51):
        yield number, orphan_case(*opts)
    yield 59, orphan_case(as_json=True)
    yield 60, orphan_case(required=True)


def workspace_case(number):
    # Match workspaceMock(t, ...) including both links and the initial
    # locations in the lock. #65 also has a partially installed dependency.
    names = ["workspace-a", "workspace-b"]
    root = {"name": "workspace-root", "version": "1.0.0", "workspaces": names}
    packages, links, members, nested = {"": root}, {}, {}, {}
    data = files({"": root})
    second = "abbrev" if number in (61, 63) else "lodash"
    for ws, name, version in [(names[0], "abbrev", "1.1.0"), (names[1], second, "1.1.1")]:
        manifest = {"name": name, "version": version}
        member = {"version": "1.0.0", "dependencies": {name: version}}
        members[ws] = member
        data |= files({ws: {"name": ws, **member}, f"tarballs/{name}@{version}": manifest})
        data[f"project/{ws}/index.js"] = data[f"project/tarballs/{name}@{version}/index.js"] = INDEX
        links[f"project/node_modules/{ws}"] = "../" + ws
        entry = {"version": version, "resolved": f"{{URL}}{name}/-/{name}-{version}.tgz"}
        if ws == names[1] and name == "abbrev":
            nested[f"{ws}/node_modules/{name}"] = entry
        else:
            packages["node_modules/" + name] = entry
        if number == 65 and ws == names[0]:
            data |= files({"node_modules/abbrev": manifest})
            data["project/node_modules/abbrev/abbrev@1.1.0.txt"] = "dirty file"

    packages.update({f"node_modules/{ws}": {"resolved": ws, "link": True} for ws in names})
    packages.update(members | nested)
    lock = dict(name=root["name"], version=root["version"], lockfileVersion=3, requires=True, packages=packages)
    data["project/package-lock.json"] = json.dumps(lock)
    flags = ["--workspace=workspace-b"] if number >= 63 else []
    return Case(["install", "--maxsockets=1", "--no-fund", "--audit", *flags], files=data, links=links,
                dirs=tuple(f"project/{ws}/node_modules" for ws in names))


def check_workspace(number, state, after):
    # packageMissing / packageDirty / packageInstalled from test/fixtures/mock-npm.js
    def package(path, name, version, status):
        base = "project/" + path + "node_modules/" + name
        if status == "missing":
            if base in state:
                raise AssertionError((number, base, "should be absent"))
            return
        pkg = json.loads(state[base + "/package.json"][2])
        index = state.get(base + "/index.js")
        marker = state.get(f"{base}/{name}@{version}.txt")
        ok = pkg == {"name": name, "version": version}
        if status == "dirty":
            ok = ok and index is None and marker is not None and marker[2] == b"dirty file"
        else:
            ok = ok and marker is None and index is not None and index[2] == INDEX.encode()
        if not ok:
            raise AssertionError((number, base, status, pkg, index, marker))

    first = "dirty" if number == 65 else "installed" if after and number <= 62 else "missing"
    package("", "abbrev", "1.1.0", first)
    second = "installed" if after else "missing"
    if number in (61, 63):
        package("workspace-b/", "abbrev", "1.1.1", second)
    else:
        package("", "lodash", "1.1.1", second)


def check_workspace_requests(number, requests):
    # The audit covers both versions or just the selected workspace.
    second = "abbrev" if number in (61, 63) else "lodash"
    audit = {"abbrev": ["1.1.0"]} if number <= 62 else {}
    audit.setdefault(second, []).append("1.1.1")
    paths = [("POST", BULK)]
    if number <= 62:
        paths.append(("GET", "/abbrev/-/abbrev-1.1.0.tgz"))
    target = ("GET", f"/{second}/-/{second}-1.1.1.tgz")
    paths.insert(2 if number == 61 else 1, target)
    if ([(r[0], r[1]) for r in requests] != paths or requests[0][2]["content-encoding"] != "gzip" or
            json.loads(gzip.decompress(requests[0][3])) != audit):
        raise AssertionError((number, requests))


def validate(number, project, results):
    code, out, err, state, requests = results[0]
    expected = 1 if number in (6, 45, 60) else 0
    if code != expected:
        raise AssertionError((number, code, err, requests))
    if 61 <= number <= 65:
        check_workspace(number, state, after=True)
        check_workspace_requests(number, requests)
        return
    allowed = [("GET", "/" + TARBALL)] if 51 <= number <= 59 else []
    if [(r[0], r[1]) for r in requests] != allowed:
        raise AssertionError((number, requests))
    if number == 6:
        ok = (json.loads(out)["error"] == {"code": 1, "summary": "command failed", "detail": "sh -c " + PREINSTALL}
              and b"preinstall failed" in err.splitlines() and state["project/events"][2] == b"preinstall\n" and
              "project/node_modules/abbrev" not in state and "project/package-lock.json" not in state)
    elif number == 17:
        ok = (state["project/node_modules/dir-dep"] == ("link", "../dir-dep") and
              json.loads((project / "node_modules/dir-dep/package.json").read_bytes()) ==
              {"name": "dir-dep", "version": "1.0.0"})
    elif 45 <= number <= 49:
        link = state.get("project/node_modules/foo")
        event = state.get("project/foo/events")
        if ("project/foo/package.json" not in state or link != (None if number == 49 else ("link", "../foo"))
                or (event is not None) != (number == 48)):
            raise AssertionError((number, link, event))
        if number == 45:
            ok = b"ESTRICTALLOWSCRIPTS" in err and b"foo@1.0.0" in err
        elif number == 46:
            ok = b"1 package had install scripts blocked" in err and b"foo@1.0.0" in err
        elif number == 47:
            ok = json.loads(out)["unreviewedScripts"] == [
                {"name": "foo", "version": "1.0.0", "path": str(project / "foo"), "scripts": {"install": EVENT}}]
        elif number == 48:
            ok = event[2] == b"install\n"
        else:
            ok = b"install-scripts" not in err
    elif number == 60:
        message = b"1 package(s) have install scripts not covered by allowScripts:\nnpm error   abbrev@1.0.0"
        ok = (b"ESTRICTALLOWSCRIPTS" in err and message in err and b"orphan@1.0.0" not in err and
              "project/node_modules/abbrev" not in state)
    else:
        pkg = "project/node_modules/abbrev/"
        ok = (state["project/node_modules/app"] == ("link", "../app") and
              json.loads(state[pkg + "package.json"][2]) == ABBREV and state[pkg + "index.js"][2] == INDEX.encode()
              and pkg + "abbrev@1.0.0.txt" not in state and "project/" + ORPHAN not in state and
              b"install-scripts" not in err)
        if number == 59:
            ok = ok and "unreviewedScripts" not in json.loads(out)
        else:
            rc, listing, _, after, query = results[1]
            ok = (ok and rc == 0 and b"No packages with unreviewed install scripts" in listing
                  and after == state and not query)
    if not ok:
        raise AssertionError(("unexpected install observation", number, out, err))


def check_install_orphans(npm, binary, isolated_env):
    cases = [*local_cases(), *orphan_cases(), *((i, workspace_case(i)) for i in range(61, 66))]
    if [i for i, _ in cases] != [6, 17, *range(45, 50), *range(51, 66)]:
        raise AssertionError("incomplete install link and orphan cases")
    archives = {f"/{name}/-/{name}-{version}.tgz": package_bytes({"name": name, "version": version},
                                                                extra={"package/index.js": INDEX})
                for name, version in [("abbrev", "1.0.0"), ("abbrev", "1.1.0"),
                                      ("abbrev", "1.1.1"), ("lodash", "1.1.1")]}

    def route(base, method, path, headers, body):
        if method == "GET" and path in archives:
            return Reply(archives[path])
        if method == "POST" and path == BULK:
            return Reply({})
        return Reply({"error": "unexpected request"}, 404)

    raw = BIN.parent / "install-orphans-raw"
    raw.mkdir(exist_ok=True)
    run = Path(tempfile.mkdtemp(dir=raw))

    def compare(item):
        number, case = item
        commands = [case.args]
        if 51 <= number <= 58:
            commands.append(["install-scripts", "ls"])
        observations = []
        baseline = None
        with Registry(route, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root = Path(tmp) / "fixture"
            data = {path: value.replace("{URL}", server.url) for path, value in case.files.items()}
            for label in ("npm", "vnpm"):
                root.mkdir()
                cwd, env = fixture(replace(case, files=data), root, isolated_env)
                env.update(server.env(), UV_THREADPOOL_SIZE="1")
                initial = snapshot(root)
                if baseline is None:
                    baseline = initial
                elif initial != baseline:
                    raise AssertionError(("install initial files differ", number, baseline, initial))
                if number >= 61:
                    check_workspace(number, initial, after=False)
                results = []
                for step, args in enumerate(commands):
                    server.requests.clear()
                    cmd = reference_command(npm, args) if label == "npm" else [binary]
                    start = time.monotonic_ns()
                    proc = subprocess.run(guard([server.server.server_port], [*cmd, *args]), cwd=cwd, env=env,
                                          stdin=subprocess.DEVNULL, capture_output=True, timeout=40)
                    elapsed = (time.monotonic_ns() - start) // 1_000_000
                    out = proc.stdout
                    if step == 0 and not proc.returncode and "--json" not in args:
                        out = checked_time(out, elapsed, run / f"{number}-{label}.stdout")
                    results.append((proc.returncode, out, proc.stderr, snapshot(root), list(server.requests)))
                validate(number, cwd, results)
                observations.append(results)
                shutil.rmtree(root)
        for step, (left, right) in enumerate(zip(*observations, strict=True)):
            compare_results(f"install.js #{number} step {step + 1}", left, right)
        return len(observations[0])

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        pairs = sum(pool.map(compare, cases))
    if pairs != 30:
        raise AssertionError(("unexpected install command count", pairs))
    print(f"Install links, orphans and workspaces: {len(cases)} fixtures, {pairs} CLI pairs match (raw in {run}).")
