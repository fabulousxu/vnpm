"""npm pack, registry-only trust decisions, source restrictions and SRI."""

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
import json
from pathlib import Path
import shutil
import tempfile

from check_archive import package_bytes
from check_cli import Case, snapshot, worker_count
from check_pack import pack
from check_registry_cli import check_registry_cases, pair
from check_tarball import package_route
from mock_registry import Registry, Reply, compare_results, run_cli
from reference import BIN
from test_ports import guard


def registry_cases():
    for store in (False, True):
        for alg in ("sha512", "sha1", "sha256", "sha384", None):
            for spec in ("p", "p@1.0.0", "@s/p", "alias@npm:p", "@s/alias@npm:p@1"):
                for opts in ("--dry-run", "--json"):
                    yield Case(f"pack {spec} {opts}"), package_route(alg, True, store)
            if alg:
                for flags in ("--json", "--silent", ""):
                    yield Case("pack p " + flags), package_route(alg, False, store)
    for opts in ["--json", "", "--dry-run", "--no-unicode", "--allow-remote=none",
                 "--allow-registry=none", "--allow-remote=root", "--allow-registry=root",
                 "--allow-registry=all", "--prefer-offline", "--ignore-scripts"]:
        for src in ("p", "p p", "./sub p", "p ./missing", "{URL}p.tgz", "{URL}p.tgz ./sub"):
            yield pack(src + " " + opts), package_route()
    for route in (Reply({},404), package_route(tar_status=404), package_route(tar_status=403),
                  package_route(no_url=True), package_route(no_versions=True),
                  package_route(notice=True)):
        for flags in ("--json", "--replace-registry-host=always", "--dry-run", "--silent"):
            yield Case("pack p " + flags), route


    yield Case("pack p --replace-registry-host=always"), package_route(mirror=True)
    yield Case("pack p --silent"), package_route(mirror=True)
    yield from age_cases(False)
    for raw in ["data:x", "ftp://127.0.0.1:1/a.tgz"]:
        yield Case("pack p --json"), described(raw)
    yield Case("pack p --json"), invalid("sha1-x")


def newest(base, method, path, headers, body):
    reply = package_route()(base, method, path, headers, body)
    if not path.endswith(".tgz"):
        reply.body["time"] = {"1.0.0": "2099-01-01T12:00:00.000Z"}
    return reply


def age_cases(relative):
    age = "--min-release-age=7" if relative else "--before=2022-01-01"
    for pick in ("@s/*", "p", "alias", "q*", "*", "!p", "p/**", "@s/pkg/**", "**/p/**", "**/pkg/**",
                 "[!]", "[^]", "[[:lower:]]", "{a..s}", "p/../q", "@s/{p..t}kg"):
        for spec in ("p", "p@1.0.0", "@s/pkg@1.0.0", "@s/alias@npm:p@1.0.0",
                     "alias@npm:p@1.0.0", "p@npm:@s/pkg@1.0.0"):
            yield Case(f"pack {spec} --json {age} '--min-release-age-exclude={pick}'"), newest


def normalize_age(r, raw, spec, pick):
    raw.mkdir(exist_ok=True, parents=True)
    (raw / "time").write_text(f"{r.start} {r.end}\n")
    for stream in ("stdout", "stderr"):
        (raw / stream).write_bytes(getattr(r, stream))
    target = spec.split("@npm:")[-1].removesuffix("@1.0.0")
    exempt = (target == "p" and pick in ("p", "*")) or (target == "@s/pkg" and pick == "@s/*")
    # Exact targets of the additional character class and brace fixtures.
    if pick in ("[[:lower:]]", "{a..s}"):
        exempt = target == "p"
    if pick == "@s/{p..t}kg":
        exempt = target == "@s/pkg"
    if exempt:
        if r.code or len(r.requests) != 3 or json.loads(r.stdout)[target]["version"] != "1.0.0":
            raise AssertionError((spec,pick,r))
        return
    code = "ENOVERSIONS" if spec == "p" else "ETARGET"
    if r.code != 1 or json.loads(r.stdout)["error"]["code"] != code or len(r.requests) != 1:
        raise AssertionError((spec,pick,r))
    if code == "ENOVERSIONS":
        if b"No versions available for p" not in r.stderr:
            raise AssertionError(r)
        return
    # npm localizes this one diagnostic to system-local time and seconds.
    valid = set()
    for second in range(r.start // 1000, r.end // 1000 + 1):
        d = datetime.fromtimestamp(second - 7*86400)
        valid.add(f"{d.month}/{d.day}/{d.year}, {(d.hour-1)%12+1}:{d.minute:02}:{d.second:02} "
                  f"{'PM' if d.hour>=12 else 'AM'}".encode())
    stamps = [b"with a date before " + v + b"." for v in valid]
    found = [s for s in stamps if r.stdout.count(s) == 1 and r.stderr.count(s) == 1]
    if len(found) != 1:
        raise AssertionError((raw, r))
    r.stdout = r.stdout.replace(found[0], b"with a date before <cutoff>.", 1)
    r.stderr = r.stderr.replace(found[0], b"with a date before <cutoff>.", 1)


def relative_age(npm, binary, isolated_env, item):
    i, (c, route) = item
    outputs = []
    with Registry(route) as reg, tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)/"fixture"
        for label, cmd in [("npm", ["node", "--no-global-search-paths", npm/"bin/npm-cli.js"]),
                           ("vnpm", [binary])]:
            r = run_cli(reg, root, c, guard([reg.server.server_port], cmd), isolated_env)
            normalize_age(r, BIN.parent / "pack_registry-raw" / f"age-{i}-{label}",
                          c.args.split()[1], c.args.rsplit("=",1)[1].rstrip("'"))
            outputs.append(r.result())
            shutil.rmtree(root)
    compare_results(f"pack age {i} {c.args}", *outputs)


def described(raw):
    pkg = {"name": "p", "version": "1.0.0", "dist": {"tarball": raw}}
    return Reply({"name": "p", "dist-tags": {"latest": "1.0.0"}, "versions": {"1.0.0": pkg}})


def invalid(value):
    def route(base, method, path, headers, body):
        reply = package_route()(base, method, path, headers, body)
        if not path.endswith(".tgz"):
            reply.body["versions"]["1.0.0"]["dist"]["integrity"] = value
        return reply
    return route


def boundary(npm, binary, isolated_env, key, c, route):
    a, b = pair("pack_registry", (key, (c,route)), npm, binary, isolated_env)
    for label, obs in [("npm",a), ("vnpm",b)]:
        raw = BIN.parent / "pack_registry-raw" / f"{key}-{label}"
        raw.mkdir(exist_ok=True, parents=True)
        (raw / "stdout").write_bytes(obs[1])
        (raw / "stderr").write_bytes(obs[2])
        (raw / "requests").write_text(repr(obs[4]))
    return a, b


def check_boundaries(npm, binary, isolated_env):
    for i, path in enumerate(["file:a.tgz", "./a.tgz", "file:./missing.tgz", "foo"]):
        data = package_bytes()
        c = Case("pack p --allow-file=all --json", files={"project/a.tgz": data})
        a, b = boundary(npm, binary, isolated_env, f"path-{i}", c, described(path))
        if (b[0] != 1 or json.loads(b[1])["error"]["code"] != "ERR_INVALID_URL" or
                b"ERR_INVALID_URL" not in b[2] or [r[1] for r in b[4]] != ["/p","/p"] or
                b[4] != a[4][:2] or any(k.startswith("cache/") for k in b[3]) or
                "project/p-1.0.0.tgz" in b[3] or b[3]["project/a.tgz"][2] != data):
            raise AssertionError(("unexpected registry redirection", path, b))
        if i < 2:
            if a[0] or a[3]["project/p-1.0.0.tgz"][2] != data or a[4] != b[4]:
                raise AssertionError((path,a))
        elif i == 2:
            if a[0] != 254 or b"ENOENT" not in a[2] or a[4] != b[4]:
                raise AssertionError((path,a))
        elif a[0] != 1 or b"Wrong spec type" not in a[2] or [r[1] for r in a[4][2:]] != ["/foo"]:
            raise AssertionError((path,a))
    for i, value in enumerate(["not-a-real-hash","nonsense","foo-abc","sha512-"]):
        a,b = boundary(npm, binary, isolated_env, f"sri-{i}", Case("pack p --json"), invalid(value))
        path = "project/p-1.0.0.tgz"
        if (a[0] or b[0] != 1 or json.loads(b[1])["error"]["code"] != "EINTEGRITY" or
                b"EINTEGRITY" not in b[2] or [r[1] for r in a[4]] != ["/p","/p","/p/-/p-1.0.0.tgz"] or
                b[4] != a[4][:2] or path in b[3] or a[3][path][2][:2] != b"\x1f\x8b" or
                a[3] != b[3] | {path: a[3][path]}):
            raise AssertionError(("invalid integrity", value, a, b))
    for flags in ("--json","--dry-run"):
        a,b = boundary(npm, binary, isolated_env, flags, Case("pack p " + flags), package_route(mirror=True))
        if (a[0] != 1 or b[0] != 1 or b"syscall connect" not in a[2] or
                b"connect EACCES 127.0.0.1:1" not in a[2] or b"code ECONNREFUSED" not in b[2] or
                a[3:] != b[3:] or [r[1] for r in a[4]] != ["/p","/p"]):
            raise AssertionError(("blocked connection", flags, a, b))
        if flags == "--json":
            if (json.loads(a[1])["error"]["code"] != "EACCES" or
                    json.loads(b[1])["error"]["code"] != "ECONNREFUSED"):
                raise AssertionError((a,b))
        elif a[1] or b[1]:
            raise AssertionError((a,b))
    print("Pack registry: 8 disallowed source or integrity changes and 2 OS network error differences checked.")


def check_git(npm, env, binary, isolated_env):
    from check_git_source import source, pair as git_pair, assert_cleanup_boundary
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        repo = Path(tmp) / "source"
        commits = source(repo, env)
        before = snapshot(repo)
        url = "git+" + repo.as_uri()
        cases = [f"pack --ignore-scripts --allow-git={policy} {url}{ref} {flags}"
                 for policy in ["none", "root", "all"]
                 for flags in ["--json", "--dry-run", "--silent"]
                 for ref in ["", "#v1.0.0", "#path:sub", "#semver:^1", "#missing", "#" + commits[1]]]

        def check(item):
            i, cmd = item
            key = f"pack-{i}"
            a,b = git_pair(npm, binary, isolated_env, (key,cmd))
            if "--allow-git=all" in cmd and "#missing" not in cmd:
                return assert_cleanup_boundary(key, a, b)
            compare_results(f"Git pack {cmd}", a, b)
            return 0

        with ThreadPoolExecutor(max_workers=worker_count()) as pool:
            residues = [v for v in pool.map(check, enumerate(cases)) if v]
        if before != snapshot(repo):
            raise AssertionError("Git pack changed the source worktree or history")
    print(f"Git pack: {len(cases)-len(residues)} CLI matches. Separate upstream temporary file counts: {residues}")


def check_pack_registry(npm, env, binary, isolated_env):
    check_registry_cases("pack_registry", list(registry_cases()), npm, binary, isolated_env)
    relative = list(age_cases(True))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(lambda item: relative_age(npm, binary, isolated_env, item), enumerate(relative)))
    print(f"Pack min-release-age: {len(relative)} CLI cases match with checked cutoff timestamps.")
    check_boundaries(npm, binary, isolated_env)
    check_git(npm, env, binary, isolated_env)
