"""Inventory additional tarballs by resolving the original unlocked smoke project offline.

Run with bash scripts/loopback.sh. This never supplies a lock to the smoke tests.
Only the preparation step uses --package-lock-only and --ignore-scripts.
"""

import argparse
import json
from pathlib import Path
import subprocess
import tempfile

from check_smoke_inputs import PROJECT, document, git
from mock_registry import Registry, Reply
from reference import REVISION, SOURCE, check_temp_root, export_reference, isolated_env
from smoke_snapshot import (baseline, encode_index, manifest_entries, metadata_name,
                            read_metadata, regular)
from test_ports import guard
from upstream_registry import require_loopback


def metadata_dispatch(root, hashes, missing):
    def dispatch(_, method, path, headers, body):
        if method != "GET" or body or "authorization" in headers or "npm-otp" in headers:
            raise ValueError(("unexpected metadata request", method, path))
        name = metadata_name(path)
        if name not in hashes:
            missing.add(name)
            return Reply({"error": "no local metadata"}, 404)
        _, entry, _ = read_metadata(root, name, hashes[name])
        return Reply(entry.data(), headers={"content-type": "application/json", "cache-control": "public,max-age=300"})
    return dispatch


def resolve(root, report):
    require_loopback()
    temp = check_temp_root()
    project, packages = baseline()
    if report.resolve() != report or report.is_relative_to(SOURCE):
        raise ValueError("resolution report requires a new directory outside npm-src")
    hashes = document(encode_index(root))["metadata"]
    report.mkdir(mode=0o700)
    missing = set()
    with tempfile.TemporaryDirectory(prefix="vnpm-smoke-resolution-", dir=temp) as tmp:
        base = Path(tmp)
        npm = base / "npm"
        export_reference(npm)
        env = isolated_env(base)
        work = base / "project"
        (work / "package.json").write_bytes(git("cat-file", "blob", REVISION + ":" + PROJECT + "package.json"))
        with Registry(metadata_dispatch(root, hashes, missing)) as registry:
            args = ["node", "--max-old-space-size=500", "--no-global-search-paths", npm / "bin/npm-cli.js",
                    "install", "--package-lock-only", "--ignore-scripts", "--no-audit", "--no-fund",
                    "--no-update-notifier", "--fetch-retries=0", "--json"]
            run = subprocess.run(guard([registry.server.server_port], args), cwd=work, env=env | registry.env(),
                                 capture_output=True, timeout=280)
        paths = [p for _, p, *_ in registry.requests]
        for key, data in (("paths", paths), ("absent", sorted(missing)), ("exit", run.returncode)):
            (report / (key + ".json")).write_text(json.dumps(data) + "\n")
        (report / "stdout").write_bytes(run.stdout)
        (report / "stderr").write_bytes(run.stderr)
        print(f"Resolution: {len(paths)} metadata GETs, missing {sorted(missing)}, exit {run.returncode}.")
        run.check_returncode()
        if missing:
            raise ValueError("incomplete metadata, including optional requests")
        if (work / "node_modules").exists() or document(regular(work / "package.json")) != project:
            raise ValueError("resolution changed the project or installed packages")
        raw = regular(work / "package-lock.json")
        lock = document(raw)
        for key, value in project.items():
            if lock["packages"][""].get(key) != value:
                raise ValueError(f"unexpected lock root: {key}")
        additional = manifest_entries(lock["packages"]).keys() - manifest_entries(packages).keys()
        print(f"{len(lock['packages']) - 1} locations, {len(additional)} additional archives.")
        (report / "package-lock.json").write_bytes(raw)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("report", type=Path, help="new directory for the lock and raw results")
    args = parser.parse_args()
    resolve(args.root.absolute(), args.report.absolute())
