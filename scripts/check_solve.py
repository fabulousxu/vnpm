"""Compare load through verification with unmodified pacote on local fixtures."""

from concurrent.futures import ThreadPoolExecutor
import hashlib
import base64
from itertools import product
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from check_archive import package_bytes
from check_cli import snapshot, worker_count
from check_data import json_equal
from check_fetch import normalize_cache
from check_ideal import ORACLE, package
from check_package_extensions import tree_cases
from check_patched_dependencies import tree_patches
from check_yarn import tree_yarn, pinned_archives, check_unknown_digest
from mock_registry import Registry, Reply
from test_ports import guard


def route(base, method, path, headers, body):
    docs = {
        "a": {
            "1.0.0": {"dependencies": {"b": "1"}},
            "1.5.0": {"dependencies": {"b": "^2"}},
            "2.0.0": {"dependencies": {"b": "2"}},
        },
        "b": {"1.0.0": {}, "2.0.0": {}},
        "c": {"1.0.0": {"peerDependencies": {"b": "1"}}},
        "bad": {"1.0.0": {"os": ["!linux"]}},
        "opt": {"1.0.0": {"optionalDependencies": {"bad": "1"}}},
    }
    name = path.lstrip("/")
    if name == "remote.tgz":
        return Reply(package_bytes({"name": "remote", "version": "1.0.0"}))
    if name not in docs:
        return Reply({"error": "not found"}, 404)
    doc = package(name, docs[name])
    doc["time"] = {}
    for i, (ver, data) in enumerate(doc["versions"].items()):
        data["dist"] = {"tarball": base + name + "-" + ver + ".tgz", "shasum": "cd"*20}
        doc["time"][ver] = f"202{i}-02-01T00:00:00.000Z"
    return Reply(doc)


def pair(npm, binary, isolated_env, i, d):
    def respond(*params):
        reply = route(*params)
        if d.get("cached"):
            reply.headers["cache-control"] = "public, max-age=3600"
        if d.get("unique") and isinstance(reply.body, dict):
            for info in reply.body.get("versions", {}).values():
                content = package_bytes({k: v for k, v in info.items() if k != "dist"})
                info["dist"]["shasum"] = hashlib.sha1(content).hexdigest()
        return reply

    with Registry(respond, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "fixture"
        inp = json.loads(json.dumps(d).replace("{URL}", server.url))
        inp.update(root=str(root / "project"))
        options = inp["options"]
        options.update(registry=server.url, authType="web", npmCommand=inp.get("command", "install"),
                       userAgent="vnpm-arborist-test", fetchRetries=0, offline=False,
                       cache=str(root / "cache/_cacache"))
        results = []
        for label in ["npm", "vnpm"]:
            root.mkdir()
            env = isolated_env(root)
            env.update(server.env())
            if d.get("extensions"):
                # The original and injected edges start concurrent cache
                # lookups. Keep the exact request ordering assertion.
                env["UV_THREADPOOL_SIZE"] = "1"
            if "tz" in d:
                env["TZ"] = d["tz"]
            env["npm_config_user_agent"] = "vnpm-arborist-test"
            for loc, info in {"": inp["pkg"], **inp.get("nodes", {})}.items():
                directory = root / "project" / loc
                directory.mkdir(parents=True, exist_ok=True)
                (directory / "package.json").write_text(json.dumps(info))
            if "lock" in inp:
                (root / "project/package-lock.json").write_text(json.dumps(inp["lock"]))
            if "yarn" in inp:
                (root / "project/yarn.lock").write_text(inp["yarn"])
            for path, data in inp.get("patches", {}).items():
                file = root / "project" / path
                if not file.resolve().is_relative_to(root/"project"):
                    raise AssertionError("unexpected fixture path")
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(data)
            if inp.get("patchSymlink"):
                (root / "outside.patch").write_bytes(b"fixture outside the project")
                (root / "project/linked.patch").symlink_to("../outside.patch")
            if "tarball" in inp:
                (root / "project/p.tgz").write_bytes(package_bytes(inp["tarball"]))
            if label == "npm":
                cmd = ["node", "--no-global-search-paths", "-e", ORACLE]
                payload = {"base": str(root), "disk": True, "real": True, "cases": [inp]}
                cwd = npm
            else:
                cmd = [binary, "solve"]
                payload = [json.dumps(inp)]
                cwd = root / "project"
            server.requests.clear()
            start = time.time_ns() // 1_000_000
            request = json.dumps(payload).encode()
            try:
                response = subprocess.run(guard([server.server.server_port], cmd), input=request,
                                          capture_output=True, env=env, cwd=cwd, timeout=40, check=True)
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as failure:
                raw = Path(tempfile.mkdtemp(prefix=f"solve-failure-{i}-{label}-", dir=binary.parent.parent))
                (raw / "input.json").write_bytes(request)
                (raw / "stdout").write_bytes(failure.stdout or b"")
                (raw / "stderr").write_bytes(failure.stderr or b"")
                (raw / "requests").write_text(repr(server.requests))
                failure.add_note(f"Solver case {i}, {label}. Raw observations in {raw}.")
                raise
            end = time.time_ns() // 1_000_000
            if response.stderr:
                raise AssertionError((d, label, response.stderr))
            (result, notices), = json.loads(response.stdout)
            files = snapshot(root)
            if any("/_cacache/index-v5/" in k for k in files):
                files = normalize_cache(files, binary.parent.parent / "solve-raw" / f"{i}-{label}",
                                        start, end, pacote=True)
            results.append((result, list(server.requests), files, notices))
            shutil.rmtree(root)
        return results


def example(deps, args=(), options=None, **extra):
    return dict(pkg={"name": "app", "version": "1.0.0", "dependencies": deps}, args=list(args),
                options=options or {}, **extra)


def cases():
    for spec, nested in product(["*", "^1", "1.0.0", "2", "3", "latest"], [False, True]):
        yield example({"a": spec}, ["--install-strategy=nested"] if nested else [],
                      dict(installStrategy="nested" if nested else "hoisted"))
    for name in ["a", "a@1", "a@latest", "a@1.5.0", "alias@npm:a@1", "bad", "opt", "missing"]:
        yield example({}, [name], requests={"add": [name]})
    for dep, spec in [("alt", "npm:a@1"), ("a", "*")]:
        for exclude in ["a", "alt", "none", "a/**", "**/a/**", "*/**", "a/**/**",
                        "[!]", "[^]", "[[:lower:]]", "{a..s}", "p/../q", "q/../a"]:
            yield example({dep: spec}, ["--before=2020-06-10", "--min-release-age-exclude=" + exclude],
                          dict(before="2020-06-10", minReleaseAgeExclude=[exclude]))
    for strategy, peer in product(["hoisted", "shallow", "nested"], [True, False]):
        yield example({"c": "1"}, ["--install-strategy="+strategy] + (["--legacy-peer-deps"] if peer else []),
                      dict(installStrategy=strategy, legacyPeerDeps=peer))
    for allow, copied, as_arg in product(["root", "all", "none"], [False, True], [False, True]):
        flags = ["--allow-directory="+allow] + (["--install-links"] if copied else [])
        nodes = {"local": {"name": "local", "version": "1.2.0", "dependencies": {"b": "2"}}}
        extra = {"requests": {"add": ["./local"]}} if as_arg else {}
        yield example({} if as_arg else {"local": "file:local"}, flags + (["./local"] if as_arg else []),
                      dict(allowDirectory=allow, installLinks=copied), nodes=nodes, **extra)
    for allow, remote in product(["root", "all", "none"], [True, False]):
        options = {"allowRemote": allow, "allowFile": allow}
        args = ["--allow-remote="+allow, "--allow-file="+allow]
        if remote:
            yield example({"remote": "{URL}remote.tgz"}, args, options)
        else:
            yield example({"p": "file:p.tgz"}, args, options, tarball={"name": "p", "version": "2.3.4"})
    for copied, permission, optional in product([False, True], ["root", "all", "none"], [False, True]):
        flags = ["--allow-directory="+permission] + (["--install-links"] if copied else [])
        field = "optionalDependencies" if optional else "dependencies"
        nodes = {"local": {"name": "local", "version": "1.1.0", field: {"inner": "file:../inner"}},
                 "inner": {"name": "inner", "version": "2.1.0"}}
        yield example({"local": "file:local"}, flags, dict(installLinks=copied, allowDirectory=permission), nodes=nodes)
    for spec in ["file:./p.tgz", "p@file:p.tgz", "./local", "file:absent", "./gone.tgz", "file:p.tgz", "{URL}remote.tgz"]:
        yield example({}, [spec, "--allow-remote=all"], dict(allowRemote="all"),
                      requests={"add": [spec]}, tarball={"name": "p", "version": "1.0.0"})
    for deps in [{"b": "2", "a": "1"}, {"a": "1", "b": "1"}, {"a": "1", "alias": "npm:a@2"},
                 {"missing": "1"}, {"bad": "2"}, {"a": "2", "c": "1"}]:
        yield example(deps, unique=True)
    for version in [1, 2, 3, 4, 5]:
        locked = {"a": {"version": "1.0.0", "requires": {"b": "1"}}, "b": {"version": "1.0.0"}}
        yield example({"a": "*"}, lock={"lockfileVersion": version, "requires": True, "dependencies": locked})
    for tz in ["UTC", "Asia/Shanghai", "America/New_York", "Europe/Prague"]:
        yield example({"b": "2"}, ["--before=2020-06-10"], dict(before="2020-06-10"), tz=tz)
    for name in ["a", "b", "opt", "c"]:
        yield example({name: "*"}, cached=True)
    yield example({"remote": "{URL}remote.tgz"}, ["--allow-remote=all"], dict(allowRemote="all"), cached=True)


def check_invalid_edges(npm, binary, isolated_env):
    # The artificial registry assigns all versions the very same checksum.
    # Arborist retains an invalid transitive dependency instead of nesting b@2.
    for i, deps in enumerate([{"a": "1", "b": "1"}, {"a": "2", "c": "1"}]):
        a, b = pair(npm, binary, isolated_env, "invalid-" + str(i), example(deps))
        if a[1:] != b[1:] or a[0][:2] != [None, []]:
            raise AssertionError((deps, a, b))
        tree = a[0][2]
        spec = "^2" if i == 0 else "2"
        if tree["node_modules/a"][9] != [["prod", "b", spec, spec, "node_modules/b", "INVALID", False]]:
            raise AssertionError((deps, tree))
        if tree["node_modules/b"][2] != "1.0.0" or "node_modules/a/node_modules/b" in tree:
            raise AssertionError((deps, tree))
        if b[0] != [["EINVALIDTREE", "Unresolved dependency b from node_modules/a", None, None], [], None]:
            raise AssertionError((deps, b))
    print("Ideal runtime: 2 equal-checksum invalid edges and vnpm rejections verified separately.")


def check_solve(npm, binary, isolated_env):
    inputs = [*cases(), *tree_cases(), *tree_patches(), *tree_yarn(), *pinned_archives()]

    def compare(item):
        i, d = item
        a, b = pair(npm, binary, isolated_env, i, d)
        if not json_equal(a[0], b[0]) or a[1:] != b[1:]:
            raise AssertionError((i, d, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(inputs)))
    print(f"Ideal runtime: {len(inputs)} trees, warnings, errors, requests and files match.")
    check_invalid_edges(npm, binary, isolated_env)
    check_patch_symlink(npm, binary, isolated_env)
    check_unknown_digest(npm, binary, isolated_env)


def check_patch_symlink(npm, binary, isolated_env):
    d = example({"b": "1"}, patchSymlink=True)
    d["pkg"]["patchedDependencies"] = {"b": "linked.patch"}
    a, b = pair(npm, binary, isolated_env, "symlink", d)
    digest = base64.b64encode(hashlib.sha512(b"fixture outside the project").digest()).decode()
    expected = json.dumps({"path": "linked.patch", "integrity": "sha512-" + digest}, separators=(",", ":"))
    if a[1:] != b[1:] or a[0][:2] != [None, []] or a[0][4]["node_modules/b"] != [expected, False]:
        raise AssertionError((d, a, b))
    if b[0] != [["EPATCHUNSAFE", "patch path escapes the project: linked.patch", None, None], [], None]:
        raise AssertionError((d, b))
    print("Patch symlink leaving the project: reference read and vnpm refusal checked separately.")
