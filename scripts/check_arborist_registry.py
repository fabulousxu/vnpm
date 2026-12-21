"""Direct reify/prune with real package bytes and cold or populated content paths."""

import ast
from dataclasses import replace
import hashlib
import json
from pathlib import Path
import tempfile

from check_arborist_ideal import online, web_cases
from check_arborist_log import normalizer
from check_arborist_reify import Reification
from check_cli import Case
from check_install_registry import archive, lock, package, route
from reference import BIN


def commands():
    for case, respond in web_cases():
        for op in ("reify", "prune"):
            # Log completion order on one connection. Separately compare
            # requests and side effects with default HTTP concurrency.
            for flags in ("--loglevel=info --max-sockets=1", "--quiet"):
                base = f"{op} --no-audit --ignore-scripts {flags}"
                yield replace(case, args=case.args.replace("ideal --quiet", base),
                              env={"UV_THREADPOOL_SIZE": "1"}), respond


def seeded(alg, corrupt=False):
    data = lock(alg=alg)
    body = archive(package())
    digest = hashlib.new(alg, body).hexdigest()
    path = f"home/.npm/_cacache/content-v2/{alg}/{digest[:2]}/{digest[2:4]}/{digest[4:]}"
    data[path] = archive(package("wrong")) if corrupt else body
    return data, path


def hits():
    for alg in ("sha1", "sha256", "sha384", "sha512"):
        data, _ = seeded(alg)
        for cmd in ("reify", "prune"):
            for opts in ("", "--prefer-offline", "--offline", "--offline --no-save",
                         "--offline --dry-run", "--prefer-online"):
                yield Case(f"{cmd} --no-audit --ignore-scripts --loglevel=info {opts}", files=data), route(alg=alg)


def check_registry_install(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="registry-", dir=dest))
    normalize = normalizer(npm, Reification)
    cases = list(commands())
    cached = list(hits())
    for i, case, issues, a, b in online(npm, root, cases + cached, normalize):
        if issues or a[0] or b[0]:
            raise AssertionError((i, case.args, issues, a[0], b[0], root))
        if i >= len(cases):
            for label, result in (("js", a), ("lean", b)):
                log = root / f"registry-{i}" / label / "http"
                requests = ast.literal_eval(log.read_text())
                expected = [("GET", "/p/-/p-1.0.0.tgz")] if "--prefer-online" in case.args else []
                if [entry[:2] for entry in requests] != expected:
                    raise AssertionError((case.args, requests, log))
                doc = result[3].get("project/node_modules/p/package.json")
                installed = ("file", 0o644, json.dumps(package()).encode())
                if doc != (None if "--dry-run" in case.args else installed):
                    raise AssertionError((case.args, doc, root))
    print(f"Arborist registry: {len(cases)} cold installs and {len(cached)} seeded cache cases "
          f"match (exit, streams, files, requests). Raw results at {root}.")
