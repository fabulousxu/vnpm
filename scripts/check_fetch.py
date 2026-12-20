"""Real npm-registry-fetch, cross-reader HTTP index and conditional requests."""

from concurrent.futures import ThreadPoolExecutor
import base64
import gzip
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from check_cli import snapshot, worker_count
from mock_registry import Registry, Reply, compare_results
from reference import BIN, isolated_env


ORACLE = """
const fetch = require('npm-registry-fetch')
const [request] = JSON.parse(require('node:fs').readFileSync(0, 'utf8'))
const {url, ...options} = JSON.parse(request)
options.cache = require("node:path").join(options.cache, "_cacache")
;(async () => {
  try {
    const r = await fetch(url, { ...options, registry: url, userAgent: 'vnpm-test', authType: 'web',
                                 npmCommand: 'fetch-test', fetchRetries: 0 })
    const data = await r.buffer()
    console.log(JSON.stringify([[String(r.status), data.toString("base64")]]))
  } catch (e) {
    console.log(JSON.stringify([['error', e.code]]))
  }
})()
"""


def verify_advisory(files, name, item):
    if set(item) != {"key", "integrity", "time", "size"}:
        raise AssertionError((name, item))
    def address(area, digest):
        base = name.split("/index-v5/")[0]
        return f"{base}/{area}/{digest[:2]}/{digest[2:4]}/{digest[4:]}"
    if name != address("index-v5", hashlib.sha256(item["key"].encode()).hexdigest()):
        raise AssertionError((name, item["key"]))
    algo, digest = item["integrity"].split("-", 1)
    expected = base64.b64decode(digest, validate=True)
    data = files[address("content-v2/sha512", expected.hex())]
    # cacache stores JS string length, while the content address covers
    # the complete UTF-8 bytes. Verify the exact lengths in both encodings.
    text = data[2].decode("utf-8")
    payload = json.loads(text)
    canonical = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode()
    if (algo != "sha512" or data[0] != "file" or len(text.encode("utf-16le")) != 2 * item["size"] or
            data[2] != canonical or hashlib.sha512(data[2]).digest() != expected):
        raise AssertionError((name, item, data))
    seed = json.dumps([payload["name"], payload.get("source")], ensure_ascii=False, separators=(",", ":")).encode()
    identifier = base64.b64encode(hashlib.sha512(seed).digest()).decode()
    if payload["id"] != identifier or item["key"] != "security-advisory:" + payload["name"] + ":" + identifier:
        raise AssertionError((name, item, payload))


def normalize_cache(files, raw, start, end, known=None, pacote=False, audit=False):
    """Only replace timestamps in verified HTTP, opted-in pacote and advisory rows."""
    raw.mkdir(exist_ok=True, parents=True)
    (raw / "time").write_text(f"{start} {end}\n")
    result = dict(files)
    if known is None:
        known = set()
    for name, value in files.items():
        if "/_cacache/index-v5/" not in name or value[0] != "file":
            continue
        (raw / Path(name).name).write_bytes(value[2])
        normalized = []
        for row in value[2].split(b"\n"):
            if not row:
                normalized.append(row)
                continue
            checksum, payload = row.split(b"\t")
            if checksum != hashlib.sha1(payload).hexdigest().encode():
                raise AssertionError((raw, name, row))
            item = json.loads(payload)
            advisory = audit and item["key"].startswith("security-advisory:")
            if advisory:
                verify_advisory(files, name, item)
            if advisory or (pacote and item["key"].startswith("pacote:tarball:")):
                if row not in known:
                    if type(item["time"]) is not int or not start <= item["time"] <= end:
                        raise AssertionError((start, end, item))
                    known.add(row)
                stamp = b'"time":%d' % item["time"]
                if payload.count(stamp) != 1:
                    raise AssertionError((raw, payload))
                normalized.append(b"<checksum>\t" + payload.replace(stamp, b'"time":<entry>', 1))
                continue
            info = item.get("metadata", {})
            if not item["key"].startswith("make-fetch-happen:request-cache:") or "time" not in info:
                normalized.append(row)
                continue
            if row not in known:
                if (type(item["time"]) is not int or type(info["time"]) is not int or
                        not start <= info["time"] <= item["time"] <= end):
                    raise AssertionError((start, end, item))
                known.add(row)
            first = b'"time":%d' % item["time"]
            second = b'"metadata":{"time":%d' % info["time"]
            payload = payload.replace(first, b'"time":<entry>', 1)
            if payload.count(second) != 1 or payload.count(b'"time":<entry>') != 1:
                raise AssertionError(payload)
            payload = payload.replace(second, b'"metadata":{"time":<response>', 1)
            normalized.append(b"<checksum>\t" + payload)
        result[name] = *value[:-1], b"\n".join(normalized)
    return result


def scenarios():
    offline = {"offline": True}
    online = {"preferOnline": True}
    prefer = {"preferOffline": True}
    warm = Reply({"value": 1}, headers={"cache-control": "public, max-age=120", "etag": '"v1"',
                                       "last-modified": "Tue, 02 Dec 2025 11:12:13 GMT"})
    stale = Reply({"value": 2}, headers={"cache-control": "no-cache", "etag": '"v2"'})
    changed = Reply({"value": 3}, headers={"cache-control": "max-age=50", "etag": '"v3"'})
    revalidated = Reply(b"", 304, {"etag": '"v1"'})
    yield [({}, warm), ({}, None), (offline, None), (online, revalidated), (prefer, None),
           (online, changed), (offline, None)]
    yield [({}, stale), (prefer, None), (offline, None), ({}, changed), ({}, None)]
    yield [(offline, None), (prefer, warm), (offline | online, None), (prefer | online, None)]
    for r in [Reply(), Reply({"error": "missing"}, 404), Reply(b"", 204), Reply(b"x", 400),
              Reply({"error": "unavailable"}, 503), Reply(b"binary\xff\x00", headers={}),
              Reply(b"stale", headers={"cache-control": "max-age=0"}),
              Reply(b"data", headers={"vary": "accept", "etag": '"3"', "link": "<test>"}),
              Reply(gzip.compress(b"data"), headers={"content-encoding": "gzip", "etag": '"1"'})]:
        yield [({}, r), (offline, None)]
    for key, first, second in [("accept", "application/json", "application/vnd.npm.install-v1+json"),
                               ("accept-language", "de", "zh"), ("accept-encoding", "gzip", "identity")]:
        a = {"headers": {key: first}}
        b = {"headers": {key: second}}
        yield [(a, warm), (b | offline, None), (b, stale), (a | offline, None), (b | offline, None),
               (a | online, changed), (a | offline, None)]
    yield [({"headers": {"cache-control": "no-store"}}, warm), (offline, None)]
    yield [({}, warm), (online, Reply({"error": "bad"}, 500)), (offline, None)]
    for status in [500, 501, 502, 503, 504, 404]:
        yield [({}, Reply(b"ok", headers={"cache-control": "max-age=0, stale-if-error=120"})),
               (online, Reply(b"bad", status)), (offline, None)]
    for fault in ["missing", "corrupt"]:
        yield [({}, warm), (offline | {"fault": fault}, None), (offline, None), ({}, changed)]


def check_scenario(npm, binary, case, index):
    with Registry(lambda *_: reply) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp) / "fixture"
        node = ["node", "--no-global-search-paths", "-e", ORACLE]
        programs = (node, [binary, "fetch"])
        expected = []
        for mode in range(4):
            root.mkdir()
            env = isolated_env(root)
            known = set()
            for step, (opts, reply) in enumerate(case):
                cmd = programs[mode] if mode < 2 else programs[(mode + step) % 2]
                spec = dict(url=server.url + "pkg", cache=str(root / "cache"), **opts)
                fault = spec.pop("fault", None)
                if fault:
                    [content] = (root / "cache/_cacache/content-v2/sha512").glob("*/*/*")
                    if fault == "missing":
                        content.unlink()
                    else:
                        content.write_bytes(b"wrong")
                inputs = json.dumps([json.dumps(spec)]).encode()
                server.requests.clear()
                start = time.time_ns() // 1_000_000
                run = subprocess.run(cmd, cwd=npm, env=env, input=inputs, capture_output=True, timeout=25)
                end = time.time_ns() // 1_000_000
                raw = BIN.parent / "fetch-raw" / f"{index}-{mode}-{step}"
                files = normalize_cache(snapshot(root), raw, start, end, known)
                observation = run.returncode, run.stdout, run.stderr, files, list(server.requests)
                if run.returncode or len(server.requests) != int(reply is not None):
                    raise AssertionError((index, mode, step, opts, server.requests, run.stdout, run.stderr))
                if fault:
                    code = "ENOENT" if fault == "missing" else "EINTEGRITY"
                    if json.loads(run.stdout) != [["error", code]]:
                        raise AssertionError((fault, run.stdout, run.stderr))
                if mode == 0:
                    expected.append(observation)
                else:
                    compare_results(f"fetch {index} mode {mode} step {step} {opts}", expected[step], observation)
            shutil.rmtree(root)


def check_fetch(npm, binary):
    cases = list(scenarios())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(lambda it: check_scenario(npm, binary, it[1], it[0]), enumerate(cases)))
    print(f"HTTP cache: {sum(map(len, cases)) * 3} steps match (Lean, npm-to-Lean and Lean-to-npm).")
