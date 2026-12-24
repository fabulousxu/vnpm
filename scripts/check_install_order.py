"""Check reify.js _unpackNewModules and its root directory validation."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import tempfile

from check_archive import package_bytes
from check_cli import worker_count
from check_install_registry import integrity
from check_registry_cli import pair
from check_reify import install
from mock_registry import Reply, compare_results
from reference import BIN


def chains(lengths, scoped):
    app = {"name": "app", "version": "1.0.0"}
    rows = {"": app}
    blobs = {}
    for i, depth in enumerate(lengths):
        parent = app
        loc = ""
        for j in range(depth):
            name = ("@s/" if scoped else "") + chr(97 + i) + str(j)
            parent.setdefault("dependencies", {})[name] = "1"
            loc += ("/" if loc else "") + "node_modules/" + name
            parent = rows[loc] = {"version": "1.0.0"}
    for loc, row in rows.items():
        if not loc:
            continue
        name = loc.rsplit("node_modules/", 1)[1]
        blob = package_bytes({"name": name, **row})
        blobs["/" + name + ".tgz"] = blob
        row.update(resolved="{URL}" + name + ".tgz", integrity=integrity(blob))
    lock = {k: app[k] for k in ["name", "version"]}
    lock.update(lockfileVersion=3, requires=True, packages=rows)
    files = {"project/package.json": json.dumps(app), "project/package-lock.json": json.dumps(lock, indent=2) + "\n"}

    def send(base, method, path, headers, body):
        if method != "GET" or body:
            raise AssertionError((method, path, body))
        return Reply(blobs[path])

    return files, send, set(blobs)


def check_install_order(npm, binary, isolated_env):
    base = BIN.parent / "install_registry-raw"
    base.mkdir(exist_ok=True, parents=True)
    raw = Path(tempfile.mkdtemp(prefix="order-", dir=base))
    samples = product([[3, 2], [2, 3], [4, 3, 2], [1, 4, 2], [1, 2], [2, 5, 1, 3]],
                      ["ci", "install", "ci --force", "install --force"], [False, True])

    def check(item):
        i, (lengths, command, scoped) = item
        files, send, targets = chains(lengths, scoped)
        case = install(command + " --no-fund --maxsockets=1", files)
        a, b = pair("install_registry", ("order-" + str(i), (case, send)), npm, binary, isolated_env)
        for label, result in (("npm", a), ("vnpm", b)):
            dest = raw / str(i) / label
            dest.mkdir(parents=True)
            (dest / "stdout").write_bytes(result[1])
            (dest / "stderr").write_bytes(result[2])
            (dest / "status").write_text(repr((case.args, result[0])))
            (dest / "requests").write_text(repr(result[4]))
        compare_results(str(raw / str(i)), a, b)
        paths = [path for _, path, _, _ in a[4]]
        if (a[0] or len(paths) != sum(lengths) or set(paths) != targets or
                len(json.loads(a[1])["add"]) != sum(lengths)):
            raise AssertionError((raw, i, a[:3], paths))
        return len(paths)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = list(pool.map(check, enumerate(samples)))
    print(f"Nested unpacking: {len(counts)} CLI pairs, {sum(counts)} archive requests in order. Raw output in {raw}.")
