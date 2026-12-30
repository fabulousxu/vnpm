"""Git path: selectors across Arborist manifest lookup, reify and npm ci.

Prove the selected identity from the committed files as well as a separate
npm run pinned to the full commit and directory. When resolving a ref, npm can extract
the root package while reporting the requested child. Record that separately.
"""

import base64
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot, worker_count
from check_fetch import normalize_cache
from check_git_checkout_matrix import repository
from check_git_source import assert_cleanup_boundary
from reference import BIN, reference_command
from test_ports import guard

FLAGS = ["--offline", "--allow-git=all", "--ignore-scripts", "--no-audit", "--no-fund", "--json"]
ENV = {"GIT_CONFIG_NOSYSTEM": "1", "GIT_ALLOW_PROTOCOL": "file",
       "GIT_TERMINAL_PROMPT": "0", "UV_THREADPOOL_SIZE": "1"}
NAMES = {"": "checkout-root", "apps/pkg": "checkout-child", ".hidden": "checkout-hidden"}
PUBLIC = "project/package-lock.json"
HIDDEN = "project/node_modules/.package-lock.json"
APP = "project/package.json"


def address(url, revision, path):
    suffix = "path:" + path if path else ""
    fragment = "::".join(part for part in (revision, suffix) if part)
    return url + ("#" + fragment if fragment else "")


def save_raw(raw, result, files):
    raw.mkdir(parents=True, exist_ok=True)
    (raw / "status").write_text(str(result.returncode))
    (raw / "stdout").write_bytes(result.stdout)
    (raw / "stderr").write_bytes(result.stderr)
    (raw / "files.json").write_text(json.dumps(files, default=lambda b: base64.b64encode(b).decode()))


def observe(npm, program, isolated_env, root, case, commands, tag):
    root.mkdir()
    cwd, env = fixture(case, root, isolated_env)
    results = []
    known = set()
    for i, args in enumerate(commands):
        raw = BIN.parent / "git-source-raw" / f"{tag}-{i}"
        start = time.time_ns() // 1_000_000
        exe = [program] if program else reference_command(npm, args)
        r = subprocess.run(guard([], [*exe, *args, *FLAGS]), cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                           capture_output=True, timeout=45)
        end = time.time_ns() // 1_000_000
        files = snapshot(root)
        save_raw(raw, r, files)
        state = normalize_cache(files, raw, start, end, known=known, pacote=True)
        results.append((r.returncode, r.stdout, r.stderr, state))
    shutil.rmtree(root)
    return results


def install(npm, program, isolated_env, root, name, spec, mode, tag):
    app = {"name": "app", "version": "1.0.0"}
    args = ["install"]
    if mode == "dependency":
        app["dependencies"] = {name: spec}
    else:
        args.append((name + "@" if mode == "named" else "") + spec)
    c = Case(args, files={APP: json.dumps(app)}, env=ENV)
    return observe(npm, program, isolated_env, root, c, [args, ["ci"]], tag)


def check_package(row, slot, selected, version, requested, resolved):
    code, out, err, tree = row
    location = "node_modules/" + slot
    dep = json.loads(tree["project/" + location + "/package.json"][2])
    if code or err or dep != {"name": selected, "version": version}:
        raise AssertionError((requested, code, out, err, dep))
    if json.loads(tree[APP][2])["dependencies"] != {slot: requested}:
        raise AssertionError((requested, tree[APP]))
    for lock in (PUBLIC, HIDDEN):
        record = json.loads(tree[lock][2])["packages"]
        if (record[location] != {"version": version, "resolved": resolved} or
                lock == PUBLIC and record[""]["dependencies"] != {slot: requested}):
            raise AssertionError((requested, lock, record))


def compare_cleanup(tag, a, b):
    if a == b:
        return "exact"
    # Preserve every temporary clone left by the upstream process.
    (BIN.parent / "git-source-raw" / f"{tag}-npm").mkdir(exist_ok=True)
    if not assert_cleanup_boundary(tag, a, b):
        raise AssertionError((tag, a, b))
    return "clone cleanup"


def check_pin(tag, reference, actual, requested, pinned):
    # The two controls intentionally use different input specs. Only the
    # requested spec in package.json and the lock root should change.
    code, out, err, files = actual
    predicted = files.copy()
    for key in (APP, PUBLIC):
        kind, mode, content = files[key]
        before, after = (json.dumps(s).encode() for s in (requested, pinned))
        if content.count(before) != 1:
            raise AssertionError((key, requested, content))
        predicted[key] = kind, mode, content.replace(before, after, 1)
    return compare_cleanup(tag, reference, (code, out, err, predicted))


def check_git_install(npm, env, binary, isolated_env):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        repo = Path(td) / "source"
        ids = repository(repo, env)
        before = snapshot(repo)
        url = "git+" + repo.as_uri()
        first = ids["1.0.0"]
        refs = ("", "HEAD", "main", "HEAD~1", "v1.0.0", "semver:^1", first, first[:9], "missing")
        cases = list(product(refs, NAMES, ("dependency", "anonymous", "named")))
        batch = Path(td).name

        def compare(item):
            i, (ref, path, mode) = item
            name = NAMES[path]
            spec = address(url, ref, path)
            version = "2.0.0" if ref in ("", "HEAD", "main") else "1.0.0"
            root_pin = address(url, ids[version], "")
            pinned = address(url, ids[version], path)
            tag = f"git-install-{batch}-{i}"
            root = Path(td) / str(i)
            a = install(npm, None, isolated_env, root, name, spec, mode, tag + "-npm")
            b = install(npm, binary, isolated_env, root, name, spec, mode, tag + "-vnpm")
            if ref == "missing":
                if a != b or [row[0] for row in a] != [1, 1]:
                    raise AssertionError((tag, spec, a, b))
                return ["missing"] * 2
            bare = bool(path and not ref)
            lost = bool(path and ref and ref != first)
            reference = install(npm, None, isolated_env, root, name, pinned, mode, tag + "-fixed") if lost else a
            statuses = []
            for j, (original, actual, control) in enumerate(zip(a, b, reference, strict=True)):
                if bare:
                    # npm's #path: shorthand deliberately remains a compatibility
                    # case. Confirm both the root payload and the lost selector.
                    for row in (original, actual):
                        check_package(row, name, NAMES[""], version, spec, root_pin)
                        child = row[3]["project/node_modules/" + name + "/" + path + "/package.json"]
                        if json.loads(child[2]) != {"name": name, "version": version}:
                            raise AssertionError((tag, j, child))
                    statuses.append("bare " + compare_cleanup(f"{tag}-{j}", original, actual))
                    continue
                check_package(actual, name, name, version, spec, pinned)
                if not lost:
                    statuses.append(compare_cleanup(f"{tag}-{j}", original, actual))
                    continue
                check_package(original, name, NAMES[""], version, spec, root_pin)
                check_package(control, name, name, version, pinned, pinned)
                if (original[:3] != actual[:3] or original[3][APP] != actual[3][APP] or
                        original[3][HIDDEN] == actual[3][HIDDEN] or original[3][PUBLIC] == actual[3][PUBLIC]):
                    raise AssertionError((tag, j, original, actual))
                statuses.append("corrected " + check_pin(f"{tag}-control-{j}", control, actual, spec, pinned))
            return statuses

        with ThreadPoolExecutor(worker_count()) as pool:
            counts = Counter(step for steps in pool.map(compare, enumerate(cases)) for step in steps)
        if snapshot(repo) != before:
            raise AssertionError("Git installation modified the source")
        if (counts["missing"] != 18 or counts["exact"] + counts["clone cleanup"] != 60 or
                counts["bare exact"] + counts["bare clone cleanup"] != 12 or
                counts["corrected exact"] + counts["corrected clone cleanup"] != 72):
            raise AssertionError(counts)
    print(f"Local Git install and ci: {dict(counts)}. Corrections verified against pinned npm separately.")


def check_git_install_remote(npm, env, binary, isolated_env):
    # The pinned reference is an independent positive control on the same
    # isolated endpoint. It must use the same sequence of upload-pack phases.
    from check_git_remote import endpoint, execute, expected, sessions
    from check_git_source import source
    from git_fixture import serve

    def check(protocol):
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            base = Path(td)
            repo = base / "source"
            commits = source(repo, env)
            before = snapshot(repo)
            with serve(base, protocol) as (server, cert):
                url = endpoint(server, protocol) + "source"
                rows = [("HEAD", 2), ("main", 2), ("v1.0.0", 0), ("semver:^1", 1),
                        (commits[0][:9], 0), (commits[1], 1)]
                for i, (ref, target) in enumerate(rows):
                    tag = f"git-install-{base.name}-{protocol}-{i}"
                    spec = address(url, ref, "sub")
                    pinned = address(url, commits[target], "sub")
                    version = ("1.0.0", "1.2.0", "2.0.0")[target]

                    def run(arg, program, label, drain=False):
                        command = f"install --no-progress --ignore-scripts --allow-git=all {arg} --json"
                        row, traffic = execute(npm, binary, isolated_env, server, cert, protocol, base / "project",
                                               tag + label, command, program, drain=drain)
                        if sessions(protocol, traffic) != expected(command, protocol):
                            raise AssertionError((tag, command, traffic))
                        return row

                    original = run(spec, False, "-original")
                    actual = run(spec, True, "-actual")
                    control = run(pinned, False, "-fixed", True)
                    check_package(actual, "inner", "inner", version, spec, pinned)
                    check_package(control, "inner", "inner", version, pinned, pinned)
                    if original[:3] != actual[:3] or original[3][APP] != actual[3][APP]:
                        raise AssertionError((tag, original[:3], actual[:3]))
                    if spec == pinned:
                        compare_cleanup(tag, original, actual)
                        if control != actual:
                            raise AssertionError((tag, control, actual))
                    else:
                        file = "project/node_modules/inner/package.json"
                        pkg = json.loads(original[3][file][2])
                        if pkg["name"] != "sample" or pkg["version"] != version:
                            raise AssertionError((tag, file, pkg))
                        if check_pin(tag, control, actual, spec, pinned) != "exact":
                            raise AssertionError((tag, "pinned control failed to drain"))
            if snapshot(repo) != before:
                raise AssertionError("remote Git installation modified its source")

    with ThreadPoolExecutor(3) as pool:
        list(pool.map(check, ("git", "http", "https")))
    print("Git loopback installs: 15 scoped corrections and 3 explicit commit controls.")
