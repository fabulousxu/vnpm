"""Single-advisory diagnostics during reification and pruning."""

import ast
from base64 import b64encode
from collections import Counter
from hashlib import sha512
from pathlib import Path
import re
import tempfile

from check_arborist_ideal import SIMPLE, INSTALLED, online
from check_arborist_log import LOG, normalizer
from check_arborist_quick import Audit, posts, P
from check_cli import Case
from check_fetch import normalize_cache
from check_install_registry import lock
from check_quick_audit import advisory, serve, Reply, BULK
from mock_registry import Registry
from reference import BIN
from tree_doctor import compare, run


ID = b64encode(sha512(b'["p",17]').digest())
DISK = b"security-advisory:p:" + ID
CALC = b"security-advisory:p:17"
GET = b"metavuln:cache:get:" + DISK
PACK = b"metavuln:packument:p"
LOAD = b"metavuln:load:" + CALC
PUT = b"metavuln:cache:put:" + DISK
TOTAL = b"metavuln:calculate:" + CALC
TAR = "/p/-/p-1.0.0.tgz"
STYLES = ("--loglevel=silly", "--loglevel=verbose", "--loglevel=http", "--loglevel=info --timing",
          "--loglevel=silly --colors", "--loglevel=silly --no-timing",
          "--loglevel=silly --logfile=logs/output.log", "--quiet --logfile=logs/output.log")
PROJECTS = (("--package-lock-only", lock()), ("", INSTALLED),
            ("--add=p --package-lock-only", SIMPLE), ("--add=p", SIMPLE))
ANSI = re.compile(rb"\x1b\[\d+m")


class Advisory(Audit):
    def validate(self):
        super().validate()
        t = self.times
        if any(k.startswith(b"metavuln:") for k in t):
            # Cache read and packument acquisition may overlap. Neither
            # overlaps the subsequent load or the optional write.
            elapsed = max(t[GET], t[PACK]) + t[LOAD] + t.get(PUT, 0)
            if not elapsed <= t[TOTAL] <= t[b"auditReport:init"]:
                raise AssertionError(("advisory bounds", t))


def matrix():
    for cmd in ("reify", "prune"):
        rules = serve(Reply({"p": [advisory()]}))
        for op, files in PROJECTS:
            for style in STYLES:
                yield Case(f"{cmd} --ignore-scripts --max-sockets=1 {style} {op}", files=files), rules
        for flags in ("", "--package-lock-only", "--add=p", "--add=p --package-lock-only",
                      "--install-strategy=linked"):
            yield Case(f"{cmd} --ignore-scripts --quiet --max-sockets=1 {flags}", files=lock()), rules


def traffic(requests):
    if posts(requests) != [P]:
        raise AssertionError(requests)
    # Resolve requests finish first. A POST must precede the audit GET.
    # The package archive has no dependency on that GET.
    index = next(i for i, r in enumerate(requests) if r[0] == "POST")
    before, after = requests[:index], requests[index:]
    if len(before) > 1 or any(r[:2] != ("GET", "/p") or r[2]["accept"] != "application/json" for r in before):
        raise AssertionError(requests)
    tar = [r for r in after if r[:2] == ("GET", TAR)]
    audit = [r for r in after if r[:2] != ("GET", TAR)]
    if (len(tar) > 1 or [r[:2] for r in audit] != [("POST", BULK), ("GET", "/p")] or
            not audit[1][2]["accept"].startswith("application/vnd.npm.install-v1+json;")):
        raise AssertionError(requests)
    return before, audit, tar


def split(stream, c, url, file=False, updated=True):
    """Index by unstyled labels. Retain the original bytes (including
    ANSI escapes and line breaks) for all comparisons."""
    if not file and "--quiet" in c.args:
        if stream:
            raise AssertionError((c.args, stream))
        return (), (), (), ()
    silly = file or "--loglevel=silly" in c.args
    timed = "--timing" in c.args or ("--loglevel=silly" in c.args and "--no-timing" not in c.args)
    plain = [ANSI.sub(b"", line) for line in stream.splitlines(keepends=True)]
    rows = stream.splitlines(keepends=True)
    selected = []

    def once(marker, begin=0):
        positions = [i for i in range(begin, len(rows)) if plain[i] == b"<pid> " + marker + b"\n"]
        if len(positions) != 1:
            raise AssertionError((marker, plain))
        return positions[0]

    def timer(name):
        return once(b"info timeEnd " + name + b" <time>s")

    post = once(b"http fetch POST 200 " + url + BULK.encode() + b" <ms>ms")
    selected.append(post)
    if timed:
        first = b"reify:loadTrees" if "--package-lock-only" in c.args else b"reify:loadBundles"
        if timer(first) >= post:
            raise AssertionError(("premature response", plain))
        selected.append(timer(b"auditReport:getReport"))
    if silly:
        if once(b"silly audit bulk request { p: [ '1.0.0' ] }") >= post:
            raise AssertionError(("report before request", plain))
        start = once(b"silly audit report {")
        stop = plain.index(b"<pid> silly }\n", start)
        selected.extend(range(start, stop + 1))
        selected.append(once(b"silly packumentCache corgi:" + url + b"/p cache-miss"))
    # The advisory cache read completes independently of the registry.
    read = []
    if timed:
        read = [timer(GET)]
        if not selected[-1] < read[0] < timer(LOAD):
            raise AssertionError(("cache read", plain))
    selected.append(once(b"http fetch GET 200 " + url + b"/p <ms>ms (cache skip)", post))
    if silly:
        selected.append(once(b"silly packumentCache corgi:" + url + b"/p set size:317 disposed:false"))
    if timed:
        selected.extend([timer(PACK), timer(LOAD)])
        if updated:
            selected.append(timer(PUT))
        elif any(PUT in row for row in rows):
            raise AssertionError(("unnecessary cache write", plain))
        selected.extend([timer(TOTAL), timer(b"auditReport:init"), timer(b"reify:audit")])
        if selected[-1] >= timer(b"reify"):
            raise AssertionError(("late report", plain))
    if selected != sorted(set(selected)) or set(read) & set(selected):
        raise AssertionError((selected, read, plain))
    mask = set(selected + read)
    return ([line for i, line in enumerate(rows) if i not in mask], [rows[i] for i in selected],
            [rows[i] for i in read], (selected, read))


def validate_pair(c, root, a, b, http, updated=True):
    if a[0] or b[0] or a[:2] != b[:2] or traffic(http[0]) != traffic(http[1]):
        raise AssertionError((c.args, a[:3], b[:3], http, root))
    host, = [r[2]["host"] for r in http[0] if r[0] == "POST"]
    differences = {}
    if http[0] != http[1]:
        differences["http"] = [[r[:2] for r in req] for req in http]
    left, right = a[3].copy(), b[3].copy()
    streams = [("stderr", a[2], b[2])]
    if LOG in left:
        x, y = left.pop(LOG), right.pop(LOG)
        if x[:2] != y[:2]:
            raise AssertionError((c.args, x[:2], y[:2]))
        streams.append((LOG, x[2], y[2]))
    if left != right:
        raise AssertionError((c.args, compare(a, b), root))
    for key, x, y in streams:
        l, r = [split(data, c, b"http://" + host.encode(), key == LOG, updated) for data in (x, y)]
        if l[:3] != r[:3] or (l[3] != r[3]) != (x != y):
            raise AssertionError((c.args, key, l, r, root))
        if x != y:
            differences[key] = (l[3], r[3])
    if differences:
        (root / "interleaving").write_text(repr(differences))
    return tuple(differences)


def reused(npm, root, norm):
    programs = (("js", ["node", "--no-global-search-paths", npm / "workspaces/arborist/bin/index.js"]),
                ("lean", [BIN / "vnpm-arborist"]))
    count = 0
    for writer, program in programs:
        def reply(*args):
            return serve(Reply({"p": [advisory(versions=span)]}))(*args)

        with Registry(reply, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            ports = [server.server.server_port]
            base = Path(td) / "base"
            dest = root / writer
            args = "--package-lock-only --no-save --ignore-scripts --fetch-retries=0 --registry=" + server.url
            span = "<1.1.0"
            seed = Case(f"reify {args} --loglevel=silly", files={
                k: v.replace("{URL}", server.url) if isinstance(v, str) else v for k, v in lock().items()})
            first = run(seed, base, program, ports)
            first.archive(dest / "seed")
            (dest / "seed/http").write_text(repr(server.requests))
            traffic(server.requests)
            known = set()
            normalize_cache(first.files, dest / "seed/rows", first.start // 10**6, first.end // 10**6, known,
                            audit=True)
            if first.status or PUT not in first.err or len(known) != 1:
                raise AssertionError((writer, first, known))
            data = {k: v[2] for k, v in first.files.items() if v[0] == "file"}
            dirs = tuple(k for k, v in first.files.items() if v[0] == "dir")
            for cmd in ("prune", "reify"):
                for span in ("<1.1.0", ">2"):
                    changed = span != "<1.1.0"
                    for flags in ("--loglevel=silly --colors", "--loglevel=silly --logfile=logs/output.log",
                                  "--loglevel=info --timing"):
                        c = Case(f"{cmd} {args} {flags}", files=data, dirs=dirs)
                        results, http = [], []
                        for label, cli in programs:
                            d = dest / str(count) / label
                            start = len(server.requests)
                            raw = run(c, base, cli, ports)
                            raw.archive(d)
                            http.append(server.requests[start:])
                            (d / "http").write_text(repr(http[-1]))
                            (d / "args").write_text(c.args)
                            rc, out, err, files = norm(c, label, raw)
                            seen = known.copy()
                            files = normalize_cache(files, d / "rows", raw.start // 10**6, raw.end // 10**6, seen,
                                                    audit=True)
                            if len(seen) != 1 + int(changed) or (PUT in err) != changed:
                                raise AssertionError((writer, label, c.args, span, seen, err, d))
                            results.append((rc, out, err, files))
                        if http[0] != http[1]:
                            raise AssertionError(http)
                        validate_pair(c, dest / str(count), *results, http, changed)
                        count += 1
    return count


def check_advisories(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="advisories-", dir=dest))
    counts = Counter()
    cases = list(matrix())
    normalize = normalizer(npm, Advisory)
    for i, c, issues, a, b in online(npm, root, cases, normalize):
        d = root / f"registry-{i}"
        http = [ast.literal_eval((d / tag / "http").read_text()) for tag in ("js", "lean")]
        diff = validate_pair(c, d, a, b, http)
        if set(diff) != {k for k, _, _ in issues}:
            raise AssertionError((c.args, issues, diff, d))
        counts[diff] += 1
    if sum(counts.values()) != len(cases):
        raise AssertionError(counts)
    exact = [(Case(f"{cmd} --package-lock-only --ignore-scripts --no-save {flags}", files=lock()),
              serve(Reply({"p": [advisory()]}))) for cmd in ("reify", "prune")
             for flags in ("--loglevel=silly --no-timing", "--loglevel=http", "--quiet",
                           "--loglevel=silly --no-timing --colors --logfile=logs/output.log")]
    for i, c, issues, a, b in online(npm, root / "exact", exact, normalize):
        if issues or a[0] or b[0]:
            raise AssertionError((c.args, i, issues, root))
    warm = reused(npm, root / "read", normalize)
    print(f"Arborist advisory cache: {len(exact)} exact, {warm} mixed-reader steps, {len(cases)} cases, interleavings {dict(counts)} at {root}.")
