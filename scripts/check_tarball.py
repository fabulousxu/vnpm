"""pacote archive CLI routes and cache indexes. Archives never run package scripts."""

from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
from urllib.parse import unquote

from check_archive import encoded, package_bytes
from check_cache import run as cache_api
from check_cli import Case, fixture, snapshot
from check_fetch import normalize_cache
from check_fund import viewer_case
from mock_registry import Registry, Reply, compare_results, run_cli
from reference import BIN
from test_ports import guard


def local_cases():
    for compressed in [True, False]:
        for pkg in [{"name": "p", "version": "1.0.0", "funding": "https://example.invalid/p"},
                    {"name": "@scope/p", "version": "2.3.4", "funding": [
                        {"type": "team", "url": "https://example.invalid/a"}, "https://example.invalid/b"]},
                    {"name": "p", "version": "0.1.0", "bin": "cli.js", "description": "你好"}]:
            files = {"project/p.tgz": package_bytes(pkg, compressed, {"package/cli.js": "void 0"})}
            for cmd in ["cache add ./p.tgz", "cache add file:p.tgz --json", "cache add p.tgz --offline",
                        "view ./p.tgz version", "view file:p.tgz --json", "view p.tgz dist --json"]:
                yield Case(cmd, files=files), Reply()
            for flags in ["", "--no-browser", "--json --no-browser", "--which=2"]:
                yield viewer_case("fund ./p.tgz " + flags, files), Reply()
    for files in [{}, {"project/p.tgz": b"bad tar"}]:
        for cmd in ["cache add ./p.tgz", "cache add ./p.tgz --json", "view ./p.tgz --json",
                    "view ./p.tgz name", "cache add ./p.tgz --silent"]:
            yield Case(cmd, files=files), Reply()
        yield viewer_case("fund ./p.tgz --json --no-browser", files), Reply()
    for flags in ["--allow-file=all", "--allow-file=none", "--allow-file=root", "--allow-file=none --json"]:
        files = {"project/p.tgz": package_bytes()}
        yield Case("cache add ./p.tgz " + flags, files=files), Reply()
        yield Case("view ./p.tgz version " + flags, files=files), Reply()
        yield viewer_case("fund ./p.tgz " + flags + " --no-browser", files), Reply()
    yield Case("cache add a.tgz b.tgz", files={"project/a.tgz": package_bytes(),
               "project/b.tgz": package_bytes({"name": "b", "version": "2.0.0"})}), Reply()


def package_route(algo="sha512", valid=True, store=False, tar_status=200, *, mirror=False,
                  no_url=False, no_versions=False, notice=False):
    data = package_bytes({"name": "p", "version": "1.0.0", "funding": "https://fund.invalid/p"})
    headers = {"cache-control": "public,max-age=300" if store else "no-store"}
    if notice:
        headers["npm-notice"] = "archive fixture"

    def route(url, method, path, request_headers, body):
        if path.endswith(".tgz"):
            if tar_status != 200:
                return Reply({"error": "download failed"}, tar_status, headers)
            return Reply(data, headers=headers)
        name = unquote(path.split("/")[-1])
        spec = {"name": name, "version": "1.0.0"}
        doc = {"name": name, "dist-tags": {"latest": "1.0.0"}, "versions": {}}
        dist = {}
        if not no_url:
            # Mirror mode explicitly replaces the URL host with our loopback registry.
            dist["tarball"] = ("http://127.0.0.1:1/" if mirror else url) + "p/-/p-1.0.0.tgz"
        if algo:
            digest = hashlib.new(algo, data if valid else b"mismatch")
            if algo == "sha1":
                dist["shasum"] = digest.hexdigest()
            else:
                dist["integrity"] = algo + "-" + encoded(digest.digest())
        if not no_versions:
            doc["versions"]["1.0.0"] = spec | {"dist": dist}
        return Reply(doc, headers=headers)
    return route


def registry_cases():
    for algo in [None, "sha1", "sha256", "sha384", "sha512"]:
        for store in [False, True]:
            for spec in ["p", "p@1.0.0", "p@^1", "alias@npm:p@1", "@org/p", "q@npm:@org/p"]:
                yield Case("cache add " + spec), package_route(algo, True, store)
            if algo:
                for flag in ["", "--json", "--silent"]:
                    yield Case("cache add p " + flag), package_route(algo, False, store)
    for flags in ["--json", "--offline", "--offline --json", "--before=2023-01-01", "--prefer-online",
                  "--prefer-offline", "--replace-registry-host=never"]:
        yield Case("cache add p " + flags), package_route(store=True)
    yield Case("cache add p --replace-registry-host=always"), package_route(mirror=True)
    for flags in ["", "--json"]:
        for error in [401, 403, 404, 429, 500]:
            yield Case("cache add p " + flags), package_route(tar_status=error)
            yield Case("cache add p " + flags), Reply({"error": "registry failed"}, error)
        for scenario in [package_route(no_url=True), package_route(no_versions=True),
                         package_route(notice=True), package_route(notice=True, store=True)]:
            yield Case("cache add p " + flags), scenario
        for spec in ["p@9", "p@missing", "@org/p@2.0.0"]:
            yield Case("cache add " + spec + " " + flags), package_route()


def remote_cases():
    for store in [True, False]:
        for flags in ["", "--allow-remote=none", "--allow-remote=root", "--allow-remote=all",
                      "--allow-remote=all --offline", "--allow-remote=all --prefer-online",
                      "--allow-remote=all --json", "--allow-remote=all --silent"]:
            for cmd in ["cache add {URL}p.tgz", "view {URL}p.tgz version"]:
                yield Case(cmd + " " + flags), package_route(store=store)
            yield viewer_case("fund {URL}p.tgz " + flags + " --no-browser", {}), package_route(store=store)
    for reply in [Reply(b"bad tar"), package_route(tar_status=404), package_route(tar_status=403),
                  package_route(notice=True)]:
        yield Case("cache add {URL}p.tgz --allow-remote=all --json"), reply
        yield Case("view {URL}p.tgz --allow-remote=all --json"), reply
        yield viewer_case("fund {URL}p.tgz --allow-remote=all --json --no-browser", {}), reply


def cases():
    yield from local_cases()
    yield from remote_cases()
    yield from registry_cases()


def roundtrip(npm, binary, isolated_env, algo):
    with Registry(package_route(algo, store=True)) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp) / "fixture"
        programs = (["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary])
        expected = []
        for mode in range(4):
            root.mkdir()
            cwd, env = fixture(Case(""), root, isolated_env)
            known = set()
            for step, command in enumerate(["cache add p", "cache add p", "cache ls", "cache ls p", "view p version"]):
                cmd = programs[mode] if mode < 2 else programs[(mode + step) % 2]
                server.requests.clear()
                start = time.time_ns() // 1_000_000
                run = subprocess.run([*cmd, *command.split()], cwd=cwd, env=env | server.env(step > 0),
                                     capture_output=True, timeout=30)
                end = time.time_ns() // 1_000_000
                raw = BIN.parent / "tarball-raw" / f"roundtrip-{algo}-{mode}-{step}"
                files = normalize_cache(snapshot(root), raw, start, end, known, pacote=True)
                observation = run.returncode, run.stdout, run.stderr, files, list(server.requests)
                if run.returncode or len(server.requests) != (3 if step == 0 else 0):
                    raise AssertionError((algo, mode, step, command, run.stdout, run.stderr, server.requests))
                if mode == 0:
                    expected.append(observation)
                else:
                    compare_results(f"tarball {algo} mode {mode} step {step}", expected[step], observation)
            shutil.rmtree(root)


def multiple_packages(npm, binary, isolated_env):
    """test/lib/commands/cache.js "cache add multiple pkgs"."""
    names = ["test-package", "test-package-two"]
    cache_batch(npm, binary, isolated_env, names, serial=False)
    cache_batch(npm, binary, isolated_env, names, serial=True)
    cache_batch(npm, binary, isolated_env, names + ["third", "fourth"], serial=False)
    for retry in names:
        cache_batch(npm, binary, isolated_env, names, serial=False, retry=retry)
    cache_rejected(npm, binary, isolated_env)
    print("Cache add: batch and sequential schedules, all metadata and archive keys read back on both sides.")


def cache_rejected(npm, binary, isolated_env):
    # Promise.all rejects the batch on a terminal response. maxsockets
    # determines which other initial requests can already be in flight.
    names = ["alpha", "beta", "gamma", "delta"]

    def serve(url, method, path, headers, body):
        if method != "GET" or body or path not in ["/" + name for name in names]:
            raise AssertionError(("unexpected cache request", method, path))
        if path == "/alpha":
            return Reply({"error": "absent"}, 403)
        name = path[1:]
        pkg = {"name": name, "version": "1.0.0", "dist": {"tarball": url + name + ".tgz"}}
        return Reply({"name": name, "versions": {"1.0.0": pkg}, "dist-tags": {"latest": "1.0.0"}},
                     headers={"cache-control": "no-store"})

    programs = [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]), ("vnpm", [binary])]
    raw = Path(tempfile.mkdtemp(prefix="rejected-", dir=BIN.parent / "tarball-raw"))
    for width in [1, 2, 3, 15]:
        case = Case(["cache", "add", *names, "--json"],
                    env={"npm_config_maxsockets": str(width), "UV_THREADPOOL_SIZE": "1"})
        with Registry(serve, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root = Path(tmp) / "fixture"
            results = []
            for label, cmd in programs:
                result = run_cli(server, root, case, guard([server.server.server_port], cmd), isolated_env)
                (raw / f"{width}-{label}").write_text(repr(result.result()))
                if (result.code != 1 or json.loads(result.stdout)["error"]["code"] != "E403"
                        or [r[1] for r in result.requests] != ["/" + n for n in names[:width]]
                        or any("/_cacache/" in path for path in result.files)):
                    raise AssertionError(("cache add rejected", width, label, result.result()))
                results.append(result.result())
                shutil.rmtree(root)
            compare_results(f"cache add rejected with {width} sockets", *results)
    print(f"Cache add rejection: 4 socket limits match, no archive or cache entry written (raw in {raw}).")


def cache_batch(npm, binary, isolated_env, names, *, serial, retry=None):
    version = "1.0.0"
    bodies = {}
    parent = BIN.parent / "tarball-raw"
    parent.mkdir(exist_ok=True)
    run = Path(tempfile.mkdtemp(prefix="serial-" if serial else "multiple-", dir=parent))

    def serve(url, method, path, headers, body):
        if method != "GET" or body or path not in bodies:
            raise AssertionError(("cache add unexpected request", method, path, body))
        if retry and path == "/" + retry and headers["accept"] != "application/json":
            return Reply({"error": "full metadata required"}, 404)
        return Reply(bodies[path], headers={"cache-control": "public,max-age=300"})

    with Registry(serve, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        urls = {}
        for name in names:
            path = f"/{name}/-/{name}-{version}.tgz"
            pkg = {"name": name, "version": version}
            bodies[path] = package_bytes(pkg)
            dist = {"tarball": server.url + path[1:],
                    "integrity": "sha512-" + encoded(hashlib.sha512(bodies[path]).digest())}
            doc = {"name": name, "dist-tags": {"latest": version}, "versions": {version: {**pkg, "dist": dist}}}
            bodies["/" + name] = json.dumps(doc, separators=(",", ":")).encode()
            # A successful full retry can be reused by the final manifest call.
            urls[name] = ["/" + name, "/" + name, path] if name == retry else ["/" + name, path, "/" + name]
        root = Path(tmp) / "fixture"
        keys = ["make-fetch-happen:request-cache:" + server.url + path[1:] for path in bodies]
        operations = [dict(op="get", key=key) for key in keys]
        results = []
        programs = [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]), ("vnpm", [binary])]
        for label, cmd in programs:
            root.mkdir()
            cwd, env = fixture(Case("", env={"npm_config_maxsockets": "1", "UV_THREADPOOL_SIZE": "1"}),
                               root, isolated_env)
            server.requests.clear()
            start = time.time_ns() // 1_000_000
            raw = run / label
            raw.mkdir()
            for step, specs in enumerate([[n] for n in names] if serial else [names]):
                args = guard([server.server.server_port], [*cmd, "cache", "add", *specs])
                proc = subprocess.run(args, cwd=cwd, env=env | server.env(), capture_output=True, timeout=40)
                (raw / f"{step}.stdout").write_bytes(proc.stdout)
                (raw / f"{step}.stderr").write_bytes(proc.stderr)
                (raw / f"{step}.exit").write_text(str(proc.returncode))
                if proc.returncode or proc.stdout or proc.stderr:
                    raise AssertionError(("cache add", label, step, proc))
            end = time.time_ns() // 1_000_000
            state = normalize_cache(snapshot(root), raw, start, end, pacote=True)
            (raw / "requests").write_text(repr(server.requests))
            reads = cache_api(npm, env, None, root / "cache/_cacache", operations)
            for key, wanted, (metadata, data) in zip(keys, bodies.values(), reads, strict=True):
                if metadata == "error" or json.loads(metadata)["key"] != key or data != encoded(wanted):
                    raise AssertionError(("cache get", label, key, metadata))
            # A batch starts with every lookup. Later requests on independent
            # keys race in npm, even with one socket. Keep the complete wire
            # trace and compare all three requests for each key. Separate
            # invocations must still finish each package before the next.
            paths = [req[1] for req in server.requests]
            if serial:
                if paths != urls[names[0]] + urls[names[1]]:
                    raise AssertionError(("serial cache schedule", label, paths))
            else:
                if paths[:len(names)] != ["/" + name for name in names]:
                    raise AssertionError(("initial cache schedule", label, paths))
                first = ["/" + n for n in names]
                direct = [n for n in names if n != retry]
                retry_trace = ["/" + retry] if retry else []
                transfers = [urls[n][1] for n in direct] + ([urls[retry][2]] if retry else [])
                expected = first + retry_trace + transfers + ["/" + n for n in direct]
                if label == "vnpm" and paths != expected:
                    raise AssertionError(("vnpm cache phases", paths, expected))
            traffic = {name: [req for req in server.requests if req[1] in urls[name]] for name in names}
            for name in names:
                if ([req[1] for req in traffic[name]] != urls[name] or
                        "install-v1" not in traffic[name][0][2]["accept"] or
                        traffic[name][1 if name == retry else 2][2]["accept"] != "application/json"):
                    raise AssertionError(("cache add per-package schedule", label, paths))
            results.append((proc.returncode, proc.stdout, proc.stderr, state, traffic))
            shutil.rmtree(root)
        compare_results("cache add multiple packages", *results)


def check_roundtrips(npm, binary, isolated_env):
    algorithms = [None, "sha1", "sha256", "sha384", "sha512"]
    with ThreadPoolExecutor(max_workers=len(algorithms)) as pool:
        list(pool.map(lambda alg: roundtrip(npm, binary, isolated_env, alg), algorithms))
    print("Tarball cache: 75 steps match in both directions, with zero requests during offline reads.")
    multiple_packages(npm, binary, isolated_env)
