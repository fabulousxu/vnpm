"""Direct Arborist diagnostics from the resolver, pacote and HTTP cache."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from pathlib import Path
import re
import shlex
import tempfile

from check_arborist_cli import expected_heap, heap_size
from check_arborist_events import Operations
from check_arborist_ideal import SIMPLE, DECLARED, EXTRA, INSTALLED, MEMBERS, PINNED, LOCAL, online, web_cases
from check_cli import Case, worker_count
from check_fetch import normalize_cache
from check_install_registry import package, route
from mock_registry import Registry, Reply
from reference import BIN
from tree_doctor import compare, pair, run


HTTP = re.compile(rb"(?m)^<pid> (?:\x1b\[35m)?http(?:\x1b\[39m)? "
                  rb"(?:fetch [A-Z]+ \d{3}|cache) https?://\S+ (0|[1-9]\d*)ms"
                  rb"(?: attempt #\d+)?(?: \(cache (?:skip|miss|hit|stale|updated|revalidated)\))?$")


class Transfer(Operations):
    patterns = (HTTP,)

    def stream(self, data):
        ids = {}

        def elapsed(match):
            prefix = match[0][:match.start(1)-match.start()]
            key = prefix.replace(b"\x1b[35mhttp\x1b[39m", b"http")
            count = ids.get(key, 0)
            ids[key] = count + 1
            value = int(match[1])
            if value > (self.result.wall + 999999) // 1000000:
                raise AssertionError(("http elapsed", match[0], self.result.wall))
            if self.transfers.setdefault((key, count), value) != value:
                raise AssertionError(("inconsistent console and file times", key, value))
            return prefix + b"<ms>" + match[0][match.end(1)-match.start():]

        data = super().stream(data)
        for pattern in self.patterns:
            data = pattern.sub(elapsed, data)
        return data

    def normalize(self, logs=()):
        self.transfers = {}
        return super().normalize(logs)


def project(data, limit, colors=False):
    # The V8 heap is known independently. Compare its exact announcement
    # after the constructor options and all actual cache operations verbatim.
    end = b"<pid> " + (b"\x1b[35minfo\x1b[39m" if colors else b"info") + b" }\n"
    before, split, logs = data.partition(end)
    if not split or b"packumentCache heap:" in data:
        raise AssertionError(data)
    return expected_heap(before + split, limit, colors) + logs


LOG = "project/logs/output.log"


def normalizer(npm, measured=Transfer):
    limit = heap_size(npm)

    def normalize(case, label, result):
        words = shlex.split(case.args) if isinstance(case.args, str) else case.args
        logs = [LOG] if "--logfile=logs/output.log" in words else []
        status, out, err, files = measured(result).normalize(logs)
        if label == "lean":
            if "--loglevel=silly" in words:
                err = project(err, limit, "--colors" in words)
            for log in logs:
                tag, mode, content = files[log]
                files[log] = tag, mode, project(content, limit)
        return status, out, err, files

    return normalize


def samples():
    for case, reply in web_cases():
        for flags in ("--loglevel=http", "--loglevel=info --timing", "--loglevel=silly"):
            yield replace(case, args=case.args.replace("--quiet", flags)), reply
    for flags in ("--loglevel=silly --colors", "--loglevel=verbose --colors", "--loglevel=notice",
                  "--loglevel=silly --logfile=logs/output.log", "--quiet --logfile=logs/output.log"):
        for spec in ("p", "p@latest", "alias@npm:p", "@scope/p"):
            name = "@scope/p" if spec == "@scope/p" else "p"
            serve = route(package(name), doc_cache="public, max-age=180")
            yield Case(f"ideal --add={spec} {flags}", files=SIMPLE), serve

            def notice(*args, respond=serve):
                r = respond(*args)
                return replace(r, headers={"npm-notice": "test announcement", "cache-control": "no-store"})

            yield Case(f"ideal --add={spec} {flags}", files=SIMPLE), notice


def local_cases():
    for files in (SIMPLE, DECLARED, EXTRA, INSTALLED, MEMBERS, PINNED):
        for cmd in ("", "--add=../p", "--add=../p --install-links", "--rm=p",
                    "--add=../q", "--add=../p --save", "--add=../p --add=../q"):
            for flags in ("--loglevel=silly", "--loglevel=silly --colors --logfile=logs/output.log"):
                yield Case(f"ideal --offline {flags} {cmd}", files={**files, **LOCAL},
                           env={"UV_THREADPOOL_SIZE": "1"})


def collect(npm, root, tests):
    normalize = normalizer(npm)

    def one(item):
        i, case = item
        js, lean = pair(npm, case, root / str(i))
        a, b = normalize(case, "js", js), normalize(case, "lean", lean)
        return i, case, compare(a, b), a, b

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        return list(pool.map(one, enumerate(tests)))


def second_attempt(status):
    serve = route()
    count = 0

    def respond(*args):
        nonlocal count
        count += 1
        if count % 2:
            return Reply({"error": "temporary"}, status)
        return serve(*args)

    return respond


def retries():
    for code in (408, 420, 429, 500, 503):
        for level in ("silly", "http", "info"):
            cmd = f"ideal --add=p --loglevel={level} --fetch-retry-mintimeout=1 --fetch-retry-maxtimeout=2"
            yield Case(cmd, files=SIMPLE), second_attempt(code)


def cache_steps(npm, root, normalize):
    """Seed once for both readers. Every later lookup starts with exactly
    the same files, including the initial timestamps and checksums."""
    js = ["node", "--no-global-search-paths", npm / "workspaces/arborist/bin/index.js"]
    programs = [("js", js), ("lean", [BIN/"vnpm-arborist"])]
    full = route()
    count = 0
    for writer, program in programs:
        for lifetime in ("public, max-age=3600", "no-cache"):
            def reply(*args):
                if mode == "seed":
                    return replace(full(*args), headers={"etag": '"1"', "cache-control": lifetime})
                if mode == "updated":
                    return replace(full(*args), headers={"etag": '"2"', "cache-control": "max-age=3600"})
                if mode == "revalidated":
                    return Reply(b"", 304, {"etag": '"1"'})
                raise AssertionError(("unexpected request", mode, args))

            with Registry(reply) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
                ports = [server.server.server_port]
                base = Path(td) / "fixture"
                dest = root / f"{writer}-{count}"
                cmd = f"ideal --add=p --fetch-retries=0 --registry={server.url}"
                mode = "seed"
                seed_case = Case(cmd+" --loglevel=silly", files=SIMPLE)
                seed = run(seed_case, base, program, ports)
                seed.archive(dest / writer)
                if len(server.requests) != 1 or seed.status or b"(cache miss)" not in seed.err:
                    raise AssertionError((writer, server.requests, seed))
                known = set()
                normalize_cache(seed.files, dest / writer / "rows", seed.start // 10**6, seed.end // 10**6, known)
                if not known:
                    raise AssertionError(seed.files)
                cached = {k: v[2] for k, v in seed.files.items() if v[0] == "file"}
                dirs = tuple(k for k, v in seed.files.items() if v[0] == "dir")
                normal = "stale" if lifetime == "no-cache" else "hit"
                items = [("--offline", normal), ("--prefer-offline", normal),
                         ("--prefer-online", "updated"), ("--prefer-online", "revalidated")]
                if normal == "hit":
                    items.append(("", "hit"))
                for option, mode in items:
                    for flags in ("--loglevel=silly", "--loglevel=http --logfile=logs/output.log"):
                        case = Case(f"{cmd} {option} {flags}", files=cached, dirs=dirs)
                        outputs, requests = [], []
                        for label, cli in programs:
                            sub = dest / str(count) / label
                            start = len(server.requests)
                            result = run(case, base, cli, ports)
                            result.archive(sub)
                            requests.append(server.requests[start:])
                            (sub / "http").write_text(repr(requests[-1]))
                            (sub / "args").write_text(case.args)
                            status, out, err, fs = normalize(case, label, result)
                            if status or f"(cache {mode})".encode() not in err:
                                raise AssertionError((case.args, mode, status, err, root))
                            fs = normalize_cache(fs, sub / "index", result.start // 10**6,
                                                 result.end // 10**6, known.copy())
                            outputs.append((status, out, err, fs))
                        problems = compare(*outputs)
                        expected = int(mode in ("updated", "revalidated"))
                        if problems or len(requests[0]) != expected or requests[0] != requests[1]:
                            raise AssertionError((case.args, mode, requests, problems, root))
                        count += 1
    return count


def check_fetch_log(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="logs-", dir=dest))
    normalize = normalizer(npm)
    tests = collect(npm, root, list(local_cases())) + online(npm, root, list(samples()), normalize)
    repeated = online(npm, root / "retry", list(retries()), normalize, 1)
    for i, case, issues, a, b in tests + repeated:
        if issues or a[0] or b[0]:
            raise AssertionError((i, case, issues, a[0], b[0], root))
    for _, case, _, a, b in repeated:
        for stream in (a[2], b[2]):
            if stream.count(b" attempt 1 failed with ") != 1 or stream.count(b" attempt #2 ") != 1:
                raise AssertionError((case, stream))
    warm = cache_steps(npm, root, normalize)
    print(f"Arborist logs: {len(tests)} direct CLI, {len(repeated)} retries and {warm} cache reads. "
          f"V8 limit checked separately. Raw logs at {root}.")
