"""Color selected by each terminal using only local package metadata."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shlex
import shutil
import tempfile
import time

from check_cli import Case, fixture, snapshot, worker_count
from check_config_terminals import capture
from check_fetch import normalize_cache
from check_install_cli import checked_time, sample
from check_ls import files as manifests
from check_outdated import root as outdated_project, route as outdated
from check_search import response as search
from check_view import route as view
from mock_registry import Registry, Reply, compare_results
from reference import BIN


def read_only(url, method, path, headers, data):
    if method != "GET" or data:
        raise AssertionError((method, path, data))
    if path.startswith("/-/v1/search?"):
        return search()
    if path == "/p":
        return view(url, method, path, headers, data)
    if path == "/update":
        return outdated(url, method, path, headers, data)
    if path == "/missing":
        return Reply({"error": "not found"}, 404)
    raise AssertionError((method, path))


def registry_cases():
    for out, err, (flags, env), cmd in product([False, True], [False, True], [
            ("", {}), ("--no-color", {}), ("--color=always", {}),
            ("--color", {"NO_COLOR": "1"}), ("", {"NO_COLOR": "1"})], [
        "view p", "view p author", "view p name version", "view p --json", "view p keywords",
        "view missing", "search AB", "search AB --parseable", "search test --json",
        "outdated", "outdated --long", "outdated --json", "outdated --parseable",
    ]):
        files = outdated_project(key="update") if cmd.startswith("outdated") else {}
        yield (out, err), Case(f"{cmd} {flags} --no-progress", files=files, env=env)


def terminal_pair(npm, binary, isolated_env, item):
    tty, case = item
    results = []
    with Registry(read_only) as server, tempfile.TemporaryDirectory(dir=npm.parent, prefix="tty-") as tmp:
        base = Path(tmp) / "fixture"
        for command in (["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]):
            base.mkdir()
            cwd, env = fixture(case, base, isolated_env)
            env.update(server.env())
            server.requests.clear()
            result = capture([*command, *shlex.split(case.args)], cwd, env, tty,
                             ports=[server.server.server_port])
            results.append((*result, snapshot(base), list(server.requests)))
            shutil.rmtree(base)
        if not results[0][-1]:
            raise AssertionError((case, "no fixture request"))
    return results


def check_registry_colors(npm, binary, isolated_env):
    def check(item):
        tty, case = item
        a, b = terminal_pair(npm, binary, isolated_env, item)
        compare_results(f"{tty} {case}", a, b)
    cases = list(registry_cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check, cases))
    print(f"Registry terminals: {len(cases)} CLI cases match (exit, raw streams, filesystem, requests).")


def preview_cases():
    # test/lib/commands/{install,update,pack,doctor}.js. Only file: deps.
    app, local, linked, _ = sample()
    basic = manifests({"": linked, "x": local})
    dirty = {**basic, **manifests({"node_modules/unused": {"name": "unused", "version": "0.0.1"}})}
    engine = manifests({"": {**app, "engines": {"npm": "^6", "node": "<14"}}})
    for out, err, flag in product([False, True], [False, True], ["", "--color", "--no-color", "--color=always"]):
        for cmd, data in [
            ("install", basic), ("install --json", dirty), ("install --long", dirty),
            ("install --engine-strict", engine), ("install", engine), ("update --depth=1", basic),
            ("pack", basic), ("pack --json", basic),
        ]:
            yield (out, err), Case(f"{cmd} {flag} --dry-run --no-audit --ignore-scripts --no-progress",
                                   files=data, env={"UV_THREADPOOL_SIZE": "1"})
        for cmd in ["doctor environment", "doctor permissions", "doctor environment --json"]:
            yield (out, err), Case(f"{cmd} {flag} --no-progress")


def preview_pair(npm, binary, isolated_env, item, raw):
    tty, case = item
    args = shlex.split(case.args)
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent, prefix="preview-") as tmp:
        base = Path(tmp) / "fixture"
        for name, command in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                              ("vnpm", [binary])]:
            base.mkdir()
            cwd, env = fixture(case, base, isolated_env)
            before = snapshot(base)
            start_ms = time.time_ns() // 1_000_000
            start = time.monotonic_ns()
            code, out, err = capture([*command, *args], cwd, env, tty)
            elapsed = (time.monotonic_ns() - start) // 1_000_000
            end_ms = time.time_ns() // 1_000_000
            after = snapshot(base)
            if {k:v for k,v in before.items() if k.startswith("project/")} != {
                    k:v for k,v in after.items() if k.startswith("project/")}:
                raise AssertionError(("preview changed project", name, case))
            dest = raw / name
            dest.mkdir(parents=True)
            (dest / "stdout").write_bytes(out)
            (dest / "stderr").write_bytes(err)
            (dest / "exit").write_text(f"{code}\n")
            if args[0] == "pack":
                keys = [json.loads(row.split(b"\t", 1)[1])["key"] for k, v in after.items()
                        if "/_cacache/index-v5/" in k and v[0] == "file"
                        for row in v[2].split(b"\n") if row]
                after = normalize_cache(after, dest, start_ms, end_ms, pacote=True)
                if keys != [f"pacote:tarball:file:{cwd}"]:
                    raise AssertionError((dest, keys))
            if code == 0 and args[0] in {"install", "update"} and "--json" not in args:
                # Verify the PTY's exact CRLF encoding before applying the same
                # summary check as the pipe suite. Keep all other bytes intact.
                lf = out.replace(b"\r\n", b"\n") if tty[0] else out
                if tty[0] and lf.replace(b"\n", b"\r\n") != out:
                    raise AssertionError(("bad terminal encoding", out))
                out = checked_time(lf, elapsed, dest / "summary")
                if tty[0]:
                    out = out.replace(b"\n", b"\r\n")
            results.append((code, out, err, after))
            shutil.rmtree(base)
    return results


def check_preview_colors(npm, binary, isolated_env):
    raw_dir = BIN.parent / "terminal-preview-raw"
    raw_dir.mkdir(exist_ok=True)

    def check(row):
        i, item = row
        dest = Path(tempfile.mkdtemp(dir=raw_dir, prefix=f"{i}-"))
        a, b = preview_pair(npm, binary, isolated_env, item, dest)
        if a != b:
            raise AssertionError((item, dest, a, b))

    cases = list(preview_cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check, enumerate(cases)))
    print(f"Preview terminals: {len(cases)} CLI cases match (exit, streams, filesystem, validated times).")
