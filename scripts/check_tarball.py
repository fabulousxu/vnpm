"""pacote archive CLI routes and cache indexes. Archives never run package scripts."""

from concurrent.futures import ThreadPoolExecutor
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
from urllib.parse import unquote

from check_archive import encoded, package_bytes
from check_cli import Case, fixture, snapshot
from check_fetch import normalize_cache
from check_fund import viewer_case
from mock_registry import Registry, Reply, compare_results
from reference import BIN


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


def check_roundtrips(npm, binary, isolated_env):
    algorithms = [None, "sha1", "sha256", "sha384", "sha512"]
    with ThreadPoolExecutor(max_workers=len(algorithms)) as pool:
        list(pool.map(lambda alg: roundtrip(npm, binary, isolated_env, alg), algorithms))
    print("Tarball cache: 75 steps match in both directions, with zero requests during offline reads.")
