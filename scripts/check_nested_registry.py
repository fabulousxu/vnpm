"""Local companion to smoke-tests/test/large-install.js. No production data.

Keep the pinned root manifest and tags. Derive a registry from the lock,
with the inert tarballs from check_nested_install. The real smoke harness
and its production-registry assertions remain separate.
"""

from collections import Counter
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import time
from urllib.parse import unquote

from check_cli import Case, fixture, snapshot
from check_install_cli import checked_time
from check_nested_install import archives
from mock_registry import Registry, Reply, compare_results
from reference import BIN, isolated_env, reference_command
from test_ports import guard


def catalog():
    files, lock = archives()
    originals = json.loads(files["project/package-lock.json"])["packages"]
    blobs, docs = {}, {}
    for loc, row in lock["packages"].items():
        if not loc:
            continue
        path = originals[loc]["resolved"].removeprefix("https://registry.npmjs.org/")
        if ":" in path or path.startswith("/") or ".." in path.split("/") or not path.endswith(".tgz"):
            raise AssertionError((loc, path))
        blob = files["project/" + row["resolved"].removeprefix("file:")]
        row["resolved"] = "{URL}" + path
        if path in blobs:
            if blob != blobs[path]:
                raise AssertionError(("different bytes at the same address", path))
            continue
        blobs[path] = blob
        with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as tf:
            info = json.load(tf.extractfile("package/package.json"))
        name, version = info["name"], info["version"]
        doc = docs.setdefault(name, {"name": name, "dist-tags": {"latest": version}, "versions": {}})
        if loc == "node_modules/" + name:
            doc["dist-tags"]["latest"] = version
        if version in doc["versions"] or "scripts" in info:
            raise AssertionError((loc, name, version))
        dist = {"tarball": row["resolved"], "integrity": row["integrity"]}
        doc["versions"][version] = {**info, "dist": dist}
    if len(docs) != 1065 or len(blobs) != 1178:
        raise AssertionError((len(docs), len(blobs)))
    docs["@emotion/react"]["dist-tags"]["11.10."] = "11.11.1"
    return files["project/package.json"], lock, blobs, docs


MISSING = Counter({"node-notifier": 6, "canvas": 2})


def respond(blobs, docs):
    def route(base, method, path, headers, body):
        if method != "GET" or body or not path.startswith("/"):
            raise AssertionError((method, path, body))
        key = path[1:]
        if key in blobs:
            return Reply(blobs[key])
        name = unquote(key)
        if name in MISSING:
            return Reply({"error": "fixture not found"}, 404)
        doc = docs[name]
        return Reply(json.dumps(doc, separators=(",", ":")).replace("{URL}", base).encode())

    return route


def verify(label, server, result, docs, locked, plain):
    code, out, err, files, requests = result
    if code:
        raise AssertionError((label, code, out[:200], err[:200]))
    if plain:
        if b"added 1264 packages in <elapsed>" not in out:
            raise AssertionError((label, out))
    elif len(json.loads(out)["add"]) != 1264:
        raise AssertionError((label, out[:200]))
    lock = json.loads(files["project/package-lock.json"][2])["packages"]
    hidden = json.loads(files["project/node_modules/.package-lock.json"][2])["packages"]
    if len(lock) != 1307 or len(hidden) != 1264 or lock[""]["dependencies"]["@emotion/react"] != "11.10.":
        raise AssertionError((label, len(lock), len(hidden)))
    expected = Counter()
    for slot, row in hidden.items():
        entry = lock[slot]
        name = entry.get("name", slot.rsplit("node_modules/", 1)[1])
        data = json.loads(files["project/" + slot + "/package.json"][2])
        if (data["name"] != name or data["version"] != entry["version"] or
                row["version"] != entry["version"] or row["integrity"] != entry["integrity"]):
            raise AssertionError((label, slot, name, entry, row))
        if not entry["resolved"].startswith(server.url):
            raise AssertionError((label, slot, entry["resolved"]))
        expected[entry["resolved"], entry["integrity"]] += 1
    metadata, tarballs = Counter(), Counter()
    for method, path, headers, body in requests:
        if method != "GET" or body:
            raise AssertionError((label, method, path, body))
        if path.endswith(".tgz"):
            tarballs[server.url + path[1:], headers["pacote-integrity"]] += 1
        else:
            if tarballs:
                raise AssertionError((label, "late metadata", path))
            metadata[unquote(path[1:])] += 1
    if tarballs != expected or len(tarballs) != 1136 or sum(v > 1 for v in tarballs.values()) != 52:
        raise AssertionError((label, len(tarballs), (tarballs - expected).most_common(2),
                              (expected - tarballs).most_common(2)))
    # With one manifest slot a successful document is fetched once.
    expected_docs = Counter() if locked else Counter(docs.keys()) + MISSING
    if metadata != expected_docs:
        raise AssertionError((label, metadata - expected_docs, expected_docs - metadata))


def run(npm, binary, raw, catalog_data, locked, plain, *, measurement=None):
    project, lock, blobs, docs = catalog_data
    cpus = sorted(os.sched_getaffinity(0))[:2]
    prefix = ["taskset", "--cpu-list", ",".join(map(str, cpus))]
    args = ["install", "--no-audit", "--no-fund", "--ignore-scripts", "--os=linux", "--cpu=x64"]
    if not plain:
        args.append("--json")
    with Registry(respond(blobs, docs), accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        server.server.socket.listen(256)
        files = {"project/package.json": project}
        if locked:
            files["project/package-lock.json"] = json.dumps(lock, indent=2).replace("{URL}", server.url) + "\n"
        env0 = {"UV_THREADPOOL_SIZE": "1"}
        if not locked:
            env0["NODE_OPTIONS"] = "--max-old-space-size=500"
        case = Case(args, files=files, env=env0)
        root = Path(tmp) / "fixture"
        results = {}
        programs = [("npm", reference_command(npm, args)), ("vnpm", [binary])]
        if measurement is not None:
            programs = measurement.order(programs)
        for label, entry in programs:
            log = raw / label
            log.mkdir(parents=True)
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            env.update(server.env())
            server.requests.clear()
            command = [*entry, *args]
            if measurement is not None:
                command = measurement.wrap(command, log)
            start = time.monotonic_ns()
            proc = subprocess.run(guard([server.server.server_port], [*prefix, *command]), cwd=cwd, env=env,
                                  stdin=subprocess.DEVNULL, capture_output=True, timeout=360)
            elapsed = time.monotonic_ns() - start
            meta = {"code": proc.returncode, "args": args, "elapsedNs": elapsed, "cpus": cpus, "env": env0}
            (log / "stdout").write_bytes(proc.stdout)
            (log / "stderr").write_bytes(proc.stderr)
            (log / "status.json").write_text(json.dumps(meta))
            (log / "requests.json").write_text(json.dumps([(m, p, h, b.hex()) for m, p, h, b in server.requests]))
            after = snapshot(root)
            for k in ("project/package-lock.json", "project/node_modules/.package-lock.json"):
                if k in after:
                    (log / Path(k).name).write_bytes(after[k][2])
            out = proc.stdout
            if plain and proc.returncode == 0:
                out = checked_time(out, elapsed // 1_000_000, log / "summary")
            results[label] = (proc.returncode, out, proc.stderr, after, list(server.requests))
            shutil.rmtree(root)
        for label in ("vnpm", *sorted(results.keys() - {"npm", "vnpm"})):
            compare_results(str(raw / label), results["npm"], results[label])
            verify(raw / label, server, results[label], docs, locked, plain)
        return len(results["vnpm"][4])


def check_nested_registry(npm, binary):
    base = BIN.parent / "install_registry-raw"
    base.mkdir(exist_ok=True, parents=True)
    raw = Path(tempfile.mkdtemp(prefix="nested-", dir=base))
    data = catalog()
    counts = []
    for locked in (True, False):
        for plain in (True, False):
            name = ("locked" if locked else "unlocked") + ("-text" if plain else "-json")
            counts.append(run(npm, binary, raw / name, data, locked, plain))
    print(f"Nested registry: {len(counts)} CLI pairs, {sum(counts)} ordered requests, 1264 packages. Raw in {raw}.")
