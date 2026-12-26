"""Peer explanations from place-dep.js, display.js and explain-eresolve.js.

Exercise both a successful replacement and a rejection with surviving warnings.
The large fixture keeps its original root tag but uses only local tarballs.
"""

import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
from itertools import product
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

from check_archive import package_bytes
from check_cli import fixture, snapshot, worker_count
from check_fetch import normalize_cache
from check_nested_install import archives
from check_module_install import TAG
from check_reify import install
from reference import BIN, isolated_env, reference_command
from test_ports import guard


def minimal(version="next", peer="^1", amount=1, section="dependencies", optional=False,
            root_id=True, many=False):
    plugins = {f"plugin-{i}": "1.0.0" for i in range(amount)}
    root = {"name": "example", "version": "3.0.0"} if root_id else {}
    root["dependencies"] = plugins.copy()
    root.setdefault(section, {})["host"] = version
    rows = {"": root}
    data = {"project/package.json": json.dumps(root)}

    def add(name, **extra):
        info = {"version": "1.0.0", **extra}
        body = package_bytes({"name": name, **info})
        data["project/" + name + ".tgz"] = body
        sri = "sha512-" + base64.b64encode(hashlib.sha512(body).digest()).decode()
        rows["node_modules/" + name] = {**info, "resolved": "file:" + name + ".tgz", "integrity": sri}

    add("host", **({"dev": True} if section == "devDependencies" else {}))
    for i, name in enumerate(plugins):
        opts = {"peerDependencies": {"host": peer}}
        if optional:
            opts["peerDependenciesMeta"] = {"host": {"optional": True}}
        if i and many:
            opts["peerDependencies"]["plugin-0"] = "*"
        add(name, **opts)
    lock = {k: root[k] for k in ["name", "version"] if k in root}
    lock.update(lockfileVersion=3, requires=True, packages=rows)
    data["project/package-lock.json"] = json.dumps(lock, indent=2) + "\n"
    return data


def cases():
    # A failed fetch is a provisional node. Keep every peer entry warning,
    # even if several entries first reach the same requesting edge.
    for opts in [{}, {"version": "11.10."}, {"version": "2.0.0"}, {"version": "*"}, {"optional": True},
                 {"amount": 2}, {"amount": 8}, {"amount": 3, "many": True}, {"section": "devDependencies"},
                 {"root_id": False}, {"peer": "^2"}, {"version": "1.0.0", "peer": "^2"}]:
        yield "install", minimal(**opts), "" if opts.get("version") == "*" else "ENOTCACHED"
    for command in ["ci", "install --package-lock-only", "install --no-save", "install --strict-peer-deps",
                    "install --legacy-peer-deps", "ci --force", "ci --loglevel=error", "ci --color=always",
                    "ci --heading=abc", "update host", "rm host"]:
        yield command, minimal(), "" if command == "rm host" else "ENOTCACHED"
    for amount, peer, version, many in [(1, "^1", "2.0.0", False), (1, "^2", "2.0.0", False),
                                        (2, "^1", "2.0.0", False), (3, "^1", "2.0.0", True),
                                        (1, "^2", "1.0.1", False)]:
        for optional in (True, False):
            data = minimal(version="file:upgrade.tgz", amount=amount, peer=peer, many=many, optional=optional)
            data["project/upgrade.tgz"] = package_bytes({"name": "host", "version": version})
            for command in ["install", "install --force", "install --strict-peer-deps",
                            "install --package-lock-only", "ci", "install --legacy-peer-deps"]:
                yield command, data, "EUSAGE" if command == "ci" else ""
    for section, optional, flag in product(["dependencies", "devDependencies"], [True, False],
                                           ["--color=always", "--heading=tool", "--loglevel=error",
                                            "--strict-peer-deps", "--force", "--legacy-peer-deps"]):
        yield "ci " + flag, minimal(section=section, optional=optional, many=True, amount=9), "ENOTCACHED"
    data, lock = archives()
    data["project/package-lock.json"] = json.dumps(lock, indent=2) + "\n"
    for command in ["install", "ci", "install --package-lock-only", "install --legacy-peer-deps",
                    "install --strict-peer-deps", "ci --force", "ci --loglevel=error"]:
        yield command, data, "ENOTCACHED"


def check_rejection(args, before, tree):
    # ci can read a new local manifest into cacache before checking its
    # version against the lock. No other side effects are permitted here.
    if "project/upgrade.tgz" not in before:
        if before != tree:
            raise AssertionError((args, "unexpected failed installation writes"))
        return
    body = before["project/upgrade.tgz"][2]
    digest = hashlib.sha512(body).hexdigest()
    key = "pacote:tarball:file:upgrade.tgz"
    address = hashlib.sha256(key.encode()).hexdigest()

    def path(area, h):
        return f"cache/_cacache/{area}/{h[:2]}/{h[2:4]}/{h[4:]}"

    content = path("content-v2/sha512", digest)
    index = path("index-v5", address)
    tag = "cache/_cacache/CACHEDIR.TAG"
    allowed = {content, index, tag, "cache/_cacache/tmp"}
    for name in list(allowed):
        allowed.update(str(p) for p in Path(name).parents if str(p).startswith("cache/"))
    changed = {k for k in before.keys() | tree.keys() if before.get(k) != tree.get(k)}
    if changed != allowed or tree[content][2] != body or tree[tag] != ("file", 0o644, TAG):
        raise AssertionError((args, changed ^ allowed, "ci before lock validation"))
    if any(tree[k] != ("dir",) for k in allowed - {tag, content, index}):
        raise AssertionError((args, "expected cache directories only"))
    sri = "sha512-" + base64.b64encode(bytes.fromhex(digest)).decode()
    row = json.loads(tree[index][2].split(b"\t", 1)[1].replace(b'"time":<entry>', b'"time":0'))
    if row != {"key": key, "integrity": sri, "size": len(body), "time": 0}:
        raise AssertionError((args, row))


def observe(npm, binary, case, raw):
    args = shlex.split(case.args)
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        root = Path(temp) / "fixture"
        for label, entry in [("npm", reference_command(npm, args)), ("vnpm", [binary])]:
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            before = snapshot(root)
            log = raw / label
            log.mkdir(parents=True)
            (log / "args").write_text(json.dumps(args))
            first = time.time_ns() // 1_000_000
            try:
                proc = subprocess.run(guard([], [*entry, *args]), cwd=cwd, env=env,
                                      capture_output=True, timeout=60)
            except subprocess.TimeoutExpired as exc:
                # subprocess.run has stopped the child. Preserve the exact
                # inputs, partial output and on-disk state before fixture
                # cleanup. A timeout never has a successful exit record.
                (log / "timeout").write_text(f"{exc.timeout}\n")
                (log / "stdout").write_bytes(exc.stdout or b"")
                (log / "stderr").write_bytes(exc.stderr or b"")
                (log / "before").write_text(repr(before))
                (log / "after").write_text(repr(snapshot(root)))
                print(f"Peer report timeout in {log}", file=sys.stderr, flush=True)
                raise
            last = time.time_ns() // 1_000_000
            (log / "exit").write_text(f"{proc.returncode}\n")
            (log / "stdout").write_bytes(proc.stdout)
            (log / "stderr").write_bytes(proc.stderr)
            tree = normalize_cache(snapshot(root), log, first, last, pacote=True)
            if proc.returncode:
                check_rejection(args, before, tree)
            results.append((proc.returncode, proc.stdout, proc.stderr, tree))
            shutil.rmtree(root)
    return results


def check_peer_reports(npm, binary):
    base = BIN.parent / "peer-raw"
    base.mkdir(exist_ok=True, parents=True)
    raw = Path(tempfile.mkdtemp(dir=base, prefix="reports-"))

    def check(item):
        i, (command, files, code) = item
        log = raw / str(i)
        case = install(command + " --no-fund", files)
        a, b = observe(npm, binary, case, log)
        if a != b:
            changed = [k for k in sorted(a[3].keys() | b[3].keys()) if a[3].get(k) != b[3].get(k)]
            raise AssertionError((log, command, a[0], b[0], a[1][:300], b[1][:300], a[2][:400], b[2][:400],
                                  changed[:10]))
        if a[0] != int(bool(code)) or (code and json.loads(a[1])["error"]["code"] != code):
            raise AssertionError((log, command, code, a[0], a[1][:300]))
        return a[2].count(b"overriding peer dependency")

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = list(pool.map(check, enumerate(cases())))
    print(f"Peer reports: {len(counts)} CLI pairs and {sum(counts)} peer warnings match. Raw output in {raw}.")
