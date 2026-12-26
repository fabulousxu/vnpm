"""npm test/lib/commands/ping.js plus loopback requests, retries and status mapping."""

from concurrent.futures import ThreadPoolExecutor
import gzip
from pathlib import Path
import re
import shutil
import tempfile

from check_cli import Case, worker_count
from check_ping_cached import check_cached_ping
from mock_registry import Registry, Reply, compare_results, run_cli
from reference import BIN


def cases():
    for flags in ["", "--json", "--silent", "--json --silent", "--loglevel=warn", "--loglevel=error",
                  "--color=always", "--heading=test", "--auth-type=legacy", "--scope=org",
                  "--local-address=127.0.0.1", "--local-address=127.0.0.1 --json",
                  "--registry={URL}custom/", "--user-agent=telescopes", "--prefer-offline", "args"]:
        yield Case("ping " + flags), [Reply({"ok": True, "test": {"time": 999}, "name": "包"})]
    for payload in [{}, b"", b"bad", b"{", b"null", True, "hi", 5, [], [1, "ok"]]:
        for flags in ["", "--json"]:
            yield Case("ping " + flags), [Reply(payload)]
    for status, body, auth in [
        (400, {"error": "bad request"}, None), (400, {"extra": True}, None), (401, b"", None),
        (401, {}, "Bearer realm=test"), (401, {}, "Basic realm=foo"), (401, {}, "OTP"),
        (401, b"one-time pass required", None), (401, {}, "IPAddress"), (401, {}, "Other"),
        (403, {"error": "forbidden"}, None), (404, {"error": "not found"}, None), (404, b"bad", None),
        (405, {}, None), (429, {"message": "retry later"}, None), (500, {"message": "error"}, None),
        (503, b"unavailable", None),
    ]:
        for flags in ["", "--json", "--color=always"]:
            yield Case("ping " + flags), [Reply(body, status, {"www-authenticate": auth} if auth else {})]
    yield Case("ping --json"), [Reply({"message": "note"}, headers={"npm-notice": "notice text"})]
    yield Case("ping"), [Reply(gzip.compress(b'{"ok":true}'), headers={"content-encoding": "gzip"})]
    for status in [408, 420, 429, 500, 502, 503, 504]:
        yield Case("ping --fetch-retries=1 --fetch-retry-mintimeout=1 --fetch-retry-maxtimeout=1"), [
            Reply({"message": "temporary"}, status), Reply({"recovered": True}),
        ]


def normalized(r, raw, *, require_both=False):
    raw.mkdir(exist_ok=True, parents=True)
    (raw / "stdout").write_bytes(r.stdout)
    (raw / "stderr").write_bytes(r.stderr)
    (raw / "interval").write_text(f"{r.start} {r.end}\n")
    values = []
    streams = []
    for stream, pattern in [(r.stdout, rb'(?m)^  "time": (\d+),$'),
                            (r.stderr, rb'(?m)PONG(?:\x1b\[39m)? (\d+)ms$')]:
        match = re.search(pattern, stream)
        if match:
            if len(re.findall(pattern, stream)) != 1:
                raise AssertionError("repeated time")
            values.append(int(match[1]))
            stream = stream[:match.start(1)] + b"<ms>" + stream[match.end(1):]
        streams.append(stream)
    if require_both and len(values) != 2:
        raise AssertionError(("expected JSON and PONG times", r.stdout, r.stderr))
    if len(set(values)) > 1 or any(ms > r.end - r.start for ms in values):
        raise AssertionError((r.start, r.end, values))
    return r.code, *streams, r.files, r.requests


def check_ping(npm, binary, isolated_env):
    raw = BIN.parent / "ping-raw"

    def compare(item):
        i, (case, replies) = item

        def route(*_):
            return replies[len(server.requests) - 1]

        with Registry(route) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root = Path(tmp) / "fixture"
            cmd = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
            a = run_cli(server, root, case, cmd, isolated_env)
            shutil.rmtree(root)
            b = run_cli(server, root, case, [binary], isolated_env)
            if len(a.requests) != len(replies):
                raise AssertionError((i, case.args, a.requests))
            compare_results(f"ping {i}: {case.args}", normalized(a, raw / f"{i}-npm"),
                            normalized(b, raw / f"{i}-vnpm"))

    tests = list(cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(tests)))
    print(f"Registry ping: {len(tests)} CLI cases match (validated time, status, streams, files and requests).")

    # Explicit safety divergence. npm disables its cache for ping, bypassing --offline.
    with Registry(lambda *_: Reply()) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp) / "fixture"
        case = Case("ping")
        cmd = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
        a = run_cli(server, root, case, cmd, isolated_env, True)
        shutil.rmtree(root)
        b = run_cli(server, root, case, [binary], isolated_env, True)
        ping = f"npm notice PING {server.url}\n".encode()
        err = (ping + b"npm error code ENOTCACHED\n" +
               f"npm error request to {server.url}-/ping failed: cache mode is 'only-if-cached' "
               "but no cached response is available.\n".encode() +
               b"npm error Log files were not written due to the config logs-max=0\n")
        want = (0, b"", ping + b"npm notice PONG <ms>ms\n", a.files, a.requests)
        if (normalized(a, raw / "offline-npm") != want or len(a.requests) != 1 or
                a.requests[0][:2] != ("GET", "/-/ping") or
                normalized(b, raw / "offline-vnpm") != (1, b"", err, a.files, [])):
            raise AssertionError(("offline ping", a, b))
    print("Offline ping divergence checked: npm performed 1 loopback GET, vnpm refused without a request.")
    check_cached_ping(npm, binary)
