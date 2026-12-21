"""Direct Arborist corruption reporting, cleanup and retry boundaries."""

import ast
from dataclasses import replace
import os
from pathlib import Path
import tempfile

from check_arborist_ideal import online
from check_arborist_log import normalizer
from check_arborist_registry import seeded
from check_arborist_reify import Reification
from check_cli import Case
from check_install_registry import archive, package, route
from reference import BIN
from tree_doctor import run


OFFLINE = [("cacheFetch", "make-fetch-happen/lib/cache/index.js:12:13"),
           ("async fetch", "make-fetch-happen/lib/fetch.js:98:7")]
MINIPASS = "minipass/dist/commonjs/index.js:"
MISMATCH = [
    ("#onEnd", "ssri/lib/index.js:116:19"),
    ("IntegrityStream.emit", "ssri/lib/index.js:88:18"),
    ("[maybeEmitEnd]", MINIPASS + "721:18"),
    ("[emitData]", MINIPASS + "811:29"),
    ("IntegrityStream.emit", MINIPASS + "767:37"),
    ("IntegrityStream.emit", "ssri/lib/index.js:90:18"),
    ("[flushChunk]", MINIPASS + "554:14"),
    ("[flush]", MINIPASS + "548:39"),
    ("[resume]", MINIPASS + "488:24"),
    ("IntegrityStream.on", MINIPASS + "642:29"),
]


def js_stack(npm, stream, colors):
    """Require the exact two upstream stacks, including ANSI markup.
    The Lean driver prints all fields at the same two inspection depths."""
    frames = OFFLINE if b"ENOTCACHED" in stream else MISMATCH
    for console in (False, True):
        lead = b"" if console else b"<pid> " + (b"\x1b[35merror\x1b[39m " if colors else b"error ")
        lines = []
        for name, loc in frames:
            module, rest = loc.split("/", 1)
            if colors and not console:
                module = f"\x1b[4m{module}\x1b[24m"
            line = f"    at {name} ({npm}/node_modules/{module}/{rest})"
            lines.append(b"\n" + lead + line.encode())
        block = b"".join(lines)
        if stream.count(block + b" {\n") != 1:
            raise AssertionError((stream, block))
        stream = stream.replace(block + b" {\n", b" {\n")
    return stream


def inspected(npm):
    normalize = normalizer(npm, Reification)

    def compare(case, label, result):
        status, out, err, snapshot = normalize(case, label, result)
        if label == "js" and status and "--loglevel=silent" not in case.args:
            err = js_stack(npm, err, "--colors" in case.args)
        return status, out, err, snapshot

    return compare


def trials():
    for alg in ("sha1", "sha256", "sha384", "sha512"):
        for cmd in ("reify", "prune"):
            for mode in ("--loglevel=info", "--loglevel=info --colors", "--quiet", "--loglevel=silent"):
                for network, bad, corrupt in [
                    (network, bad, True)
                    for network in ("", "--offline", "--prefer-offline", "--prefer-online")
                    for bad in (False, True)
                ] + [("--prefer-online", True, False)]:
                    files, path = seeded(alg, corrupt)
                    case = Case(f"{cmd} --no-audit --ignore-scripts {mode} {network}", files=files)
                    yield (case, route(alg=alg, bad=bad)), (path, network, bad, corrupt)


def aliases(npm, root):
    count = 0
    for cmd in ("reify", "prune"):
        for kind in ("hardlink", "symlink", "parent", "directory"):
            data, path = seeded("sha512", True)
            bad = data.pop(path)
            data = {k: v.replace("{URL}", "http://127.0.0.1:1/") for k, v in data.items()}
            case = Case(f"{cmd} --offline --no-audit --quiet --ignore-scripts", files=data)
            cli = [BIN / "vnpm-arborist"]

            def setup(base):
                target = base / path
                other = base / "innocent"
                other.write_bytes(bad)
                target.parent.mkdir(parents=True)
                if kind == "hardlink":
                    os.link(other, target)
                elif kind == "symlink":
                    target.symlink_to(other)
                elif kind == "parent":
                    target.parent.rename(base / "elsewhere")
                    target.parent.symlink_to(base / "elsewhere")
                    target.write_bytes(bad)
                else:
                    target.mkdir()

            with tempfile.TemporaryDirectory(dir=npm.parent) as td:
                place = Path(td) / "fixture"
                before = run(replace(case, args="version"), place, cli, setup=setup)
                after = run(case, place, cli, setup=setup)
                where = root / f"guard-{count}"
                before.archive(where / "before")
                after.archive(where / "after")
                if (before.status or after.status != 1 or not after.err or after.out
                        or before.files != after.files or b"ENOTCACHED" in after.err):
                    raise AssertionError((kind, before.status, after.status, after.err, where))
            count += 1
    return count


def check_integrity(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="integrity-", dir=dest))
    cases, checks = zip(*trials())
    protected = 0
    for i, case, issues, a, b in online(npm, root, cases, inspected(npm)):
        path, network, bad, corrupt = checks[i]
        offline = network == "--offline"
        skip_cache = network == "--prefer-online"
        expected = []
        if not corrupt:
            # A bad online response makes pacote unlink even the *valid*
            # pre-existing blob. Check this difference in isolation.
            protected += 1
            expected = [(path, None, ("file", 0o644, archive(package())))]
        if issues != expected:
            raise AssertionError((i, case.args, issues, expected, root))
        for label, (status, out, err, fs) in (("js", a), ("lean", b)):
            log = root / f"registry-{i}" / label / "http"
            requests = ast.literal_eval(log.read_text())
            count = 0 if offline else 2 if bad else 1
            if [r[:2] for r in requests] != [("GET", "/p/-/p-1.0.0.tgz")] * count:
                raise AssertionError((case.args, requests, log))
            if status != int(offline or bad):
                raise AssertionError((i, case.args, status, err, log))
            if status and (out or any(k.startswith("project/node_modules/") for k in fs)):
                raise AssertionError((case.args, out, fs, log))
            if status and "--loglevel=silent" not in case.args:
                if (b"ENOTCACHED" if offline else b"EINTEGRITY") not in err:
                    raise AssertionError((case.args, err, log))
            if corrupt and ((path in fs) != (skip_cache and not bad)):
                raise AssertionError((case.args, path, fs, log))
    guards = aliases(npm, root)
    print(f"Arborist integrity: {len(checks)-protected} corruption cases, {protected} protected "
          f"valid blobs, {guards} path refusals. JS frames checked separately. Raw results at {root}.")
