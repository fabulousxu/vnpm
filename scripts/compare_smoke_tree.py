"""Strict, optional large-install comparison. Every observed discrepancy fails the run.

Unlike the original smoke suite, this also retains byte-level and ordering
differences, including the raw cache rows before timestamp validation.
"""

import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import stat
import subprocess
import tempfile
import time

from check_fetch import normalize_cache
from check_smoke_inputs import PROJECT, git
from mock_registry import Registry
from reference import BIN, REVISION, ROOT, SOURCE, check_temp_root, export_reference, isolated_env
from smoke_snapshot import load
from test_ports import guard
from upstream_registry import require_loopback


def save(path, value):
    with path.open("x", encoding="utf-8") as output:
        json.dump(value, output, sort_keys=True)
        output.write("\n")


def file_hash(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def inventory(project):
    """Keep type and permissions, same-size edits, empty directories and dangling links."""
    result = {}
    for path in project.rglob("*"):
        mode = path.lstat().st_mode
        if stat.S_ISLNK(mode):
            value = os.readlink(path)
        elif stat.S_ISREG(mode):
            value = file_hash(path)
        elif stat.S_ISDIR(mode):
            value = None
        else:
            raise ValueError(f"unexpected install entry: {path}")
        result[path.relative_to(project).as_posix()] = mode, value
    return result


def report_directory(out, snapshot):
    if (not out.is_absolute() or out.resolve() != out or out.is_relative_to(SOURCE)
            or out.is_relative_to(snapshot.resolve())):
        raise ValueError("use a new unlinked report directory outside npm-src and the snapshot")
    out.mkdir(mode=0o700)


def verified_index(root, cache, log, start, end):
    rows = {"cache/" + k: ("file", mode & 0o777, (root / k).read_bytes())
            for k, (mode, _) in cache.items() if stat.S_ISREG(mode) and k.startswith("_cacache/index-v5/")}
    normalized = normalize_cache(rows, log / "index", start, end, pacote=True)
    return {k: (v[1], hashlib.sha256(v[2]).hexdigest()) for k, v in normalized.items()}


def dispatch(snapshot):
    def route(url, method, path, headers, body):
        if (method != "GET" or body or "authorization" in headers or "npm-otp" in headers
                or headers.get("host") != url.removeprefix("http://").rstrip("/")):
            raise ValueError(("unexpected snapshot request", method, path))
        return snapshot.reply(path)
    return route


def run(command, driver, base, log, server, locked):
    log.mkdir()
    base.mkdir()
    env = isolated_env(base) | server.env()
    project = base / "project"
    inputs = ["package.json", "package-lock.json"] if locked else ["package.json"]
    for name in inputs:
        (project / name).write_bytes(git("cat-file", "blob", REVISION + ":" + PROJECT + name))
    if not locked:
        env["NODE_OPTIONS"] = "--max-old-space-size=500"
    args = ["install", "--no-audit", "--no-fund", "--ignore-scripts", "--json"]
    server.requests.clear()
    start = time.time_ns() // 1_000_000
    try:
        with (log / "stdout").open("xb") as stdout, (log / "stderr").open("xb") as stderr:
            subprocess.run(guard([server.server.server_port], [driver, log / "usage.json", *command, *args]),
                           cwd=project, env=env, stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr,
                           timeout=600, check=True)
    finally:
        end = time.time_ns() // 1_000_000
        requests = [(m, p, h, b.hex()) for m, p, h, b in server.requests]
        save(log / "requests.json", requests)

    # measure.c returns zero when it recorded a child exit or signal.
    usage = json.loads((log / "usage.json").read_bytes())
    files = inventory(project)
    for name in ("package-lock.json", "node_modules/.package-lock.json"):
        if name in files and stat.S_ISREG(files[name][0]):
            shutil.copyfile(project / name, log / Path(name).name)
    cache = inventory(base / "cache")
    paths = Counter(p for _, p, _, _ in requests)
    for name, value in (("inventory", files), ("cache", cache), ("paths", paths)):
        save(log / (name + ".json"), value)
    index = verified_index(base / "cache", cache, log, start, end)
    save(log / "verified-index.json", index)
    print(log.name, "requests", len(requests), "entries", len(files), "cache", len(cache), usage, flush=True)
    return {"exit": usage["status"], "stdout": (log / "stdout").read_bytes(), "stderr": (log / "stderr").read_bytes(),
            "inventory": files, "requests": requests, "paths": paths, "cache": cache, "verified-index": index}


def differences(a, b):
    """Raw observations stay mandatory, even when derived summaries agree."""
    if a.keys() != b.keys():
        raise ValueError("inconsistent observation fields")
    result = {}
    for name, left in a.items():
        right = b[name]
        if name == "exit" and (left != 0 or right != 0):
            result[name] = [left, right]
        elif left != right:
            if isinstance(left, dict):
                result[name] = sorted(k for k in left.keys() | right.keys()
                                      if k not in left or k not in right or left[k] != right[k])
            else:
                i = next((i for i, (x, y) in enumerate(zip(left, right)) if x != y), min(len(left), len(right)))
                result[name] = {"first": i, "npmLength": len(left), "vnpmLength": len(right)}
    for name in ("package-lock.json", "node_modules/.package-lock.json"):
        for label, observation in (("npm", a), ("vnpm", b)):
            entry = observation["inventory"].get(name)
            if entry is None or not stat.S_ISREG(entry[0]):
                result.setdefault("missing-locks", []).append([label, name])
    return result


def compare(root, out):
    require_loopback()
    temp = check_temp_root()
    snapshot = load(root)
    report_directory(out, root)
    summary = {}
    with tempfile.TemporaryDirectory(dir=temp, prefix="vnpm-tree-") as tmp:
        base = Path(tmp)
        driver = base / "measure"
        subprocess.run(["/usr/bin/cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-O2",
                        ROOT / "scripts/measure.c", "-o", driver], check=True, cwd=base)
        npm = base / "npm"
        export_reference(npm)
        binary = shutil.copy2(BIN / "vnpm", npm / "bin/vnpm")
        node = Path(shutil.which("node")).resolve(strict=True)
        version = subprocess.check_output([node, "-v"], cwd=base, env={"NODE_DISABLE_COMPILE_CACHE": "1"})
        save(out / "meta.json", {"revision": REVISION, "node": version.decode().strip(), "host": platform.machine(),
                                 "affinity": sorted(os.sched_getaffinity(0)), "snapshot": snapshot.identity,
                                 "vnpm": file_hash(binary)})
        commands = {"npm": [node, "--no-global-search-paths", npm / "bin/npm-cli.js"], "vnpm": [binary]}
        for task, locked in (("locked", True), ("unlocked", False)):
            results = {}
            with Registry(dispatch(snapshot)) as server:
                server.server.socket.listen(256)
                for label, cmd in commands.items():
                    work = base / "fixture"
                    results[label] = run(cmd, driver, work, out / (task + "-" + label), server, locked)
                    shutil.rmtree(work)
            diff = differences(results["npm"], results["vnpm"])
            save(out / (task + "-diff.json"), diff)
            summary[task] = {k: len(v) if isinstance(v, list) and k != "exit" else v for k, v in diff.items()}
            print(task, "differences", summary[task], flush=True)
    summary["missing"] = sorted(snapshot.missing)
    save(out / "summary.json", summary)
    if any(summary.values()):
        raise SystemExit(f"Strict comparison differs. See {out / 'summary.json'}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("snapshot", type=Path)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    compare(args.snapshot.absolute(), args.report.absolute())
