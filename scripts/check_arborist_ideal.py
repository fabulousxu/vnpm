"""Standalone buildIdealTree, direct API options and local registry traffic."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
import json
from pathlib import Path
import re
import shlex
import tempfile

from check_arborist_cli import SIMPLE, pkg, manifest, collect
from check_cli import Case, worker_count
from check_fetch import normalize_cache
from check_install_registry import Registry, route, multiple, package, lock
from reference import BIN
from tree_doctor import Measured, compare, run


LOCAL = {"p/package.json": json.dumps(pkg("p", license="ISC")),
         "q/package.json": json.dumps(pkg("q", version="2.0.0"))}
DECLARED = {**manifest(pkg("app", dependencies={"p": "file:../p"})), **LOCAL}
EXTRA = {**SIMPLE, **manifest(pkg("q"), "node_modules/q/")}
INSTALLED = {**manifest(pkg("app", dependencies={"p": "1.0.0"})),
             **manifest(pkg("p", license="ISC"), "node_modules/p/")}
MEMBERS = {**manifest(pkg("root", workspaces=["pkgs/*"])), **LOCAL,
           **manifest(pkg("a"), "pkgs/a/"), **manifest(pkg("b"), "pkgs/b/")}
LOCK = {"name": "demo", "version": "1.0.0", "requires": True, "lockfileVersion": 3,
        "packages": {"": pkg("demo")}}
PINNED = {**SIMPLE, "project/package-lock.json": json.dumps(LOCK)}


def inputs():
    for files in ({}, SIMPLE, EXTRA, PINNED, DECLARED, INSTALLED, MEMBERS):
        yield files, ""
        for change in ("--no-package-lock", "--update-all", "--no-update-all", "--no-save",
                       "--rm=q", "--rm=p", "--save-hidden", "--legacy-peer-deps", "--force",
                       "--prefer-dedupe", "--dry-run", "--package-lock-only", "--omit=dev"):
            if files == INSTALLED and change == "--update-all":
                # An online update uses the registry matrix below.
                yield files, "--update-all --rm=p"
            else:
                yield files, change
    for files in ({**SIMPLE, **LOCAL}, DECLARED, MEMBERS, {**LOCAL, **EXTRA}):
        for spec in ("../p", "file:../p", "../q", "file:../p --add=../q", "../p --rm=q",
                     "../p --install-links", "../p --save-type=dev", "../p --save-type=peer",
                     "../p --save-type=peerOptional", "../p --save-type=optional",
                     "../p --save-type=prod", "../p --save-bundle", "../p --rm=p"):
            yield files, "--add=" + spec
    for flags in ("-w=a", "-w=a -w=b", "--workspaces=b --include-workspace-root"):
        for op in ("", "--add=../p", "--rm=a"):
            yield MEMBERS, flags+" "+op
    for files in (DECLARED, EXTRA, PINNED):
        yield files, "--global --rm=p"
        yield files, "--global --update=p"
    for version in (1, 2, 3, 4):
        yield {**SIMPLE, "project/package-lock.json": json.dumps({**LOCK, "lockfileVersion": version})}, ""
    yield {**SIMPLE, "project/.npmrc": "dry-run=true\nregistry=https://example.invalid/\n"}, "--rm=x"
    yield {**SIMPLE, "project/package-lock.json": "{"}, ""


def cases():
    for files, change in inputs():
        for flag in ("--quiet", "--loglevel=info", "--quiet --save", "--loglevel=info --save"):
            yield Case(f"ideal --offline {change} {flag}", files=files, env={"UV_THREADPOOL_SIZE": "1"})


def web_cases():
    for cmd in ("--add=p", "--add=p@1", "--add=p@^1", "--add=p@latest", "--add=alias@npm:p",
                "--add=p --save-type=dev", "--add=p --save-type=peerOptional", "--add=p --save-bundle",
                "--add=p --no-save", "--add=p --dry-run", "--add=p --package-lock-only"):
        for flags in ("", "--save", "--save --cache=../other/_cacache", "--cache=../other/_cacache"):
            yield Case(f"ideal --quiet {cmd} {flags}", files=SIMPLE), route(doc_cache="public, max-age=90")
    for field in ("dependencies", "devDependencies", "peerDependencies", "optionalDependencies"):
        files = manifest(pkg("root", **{field: {"p": "*"}}))
        for options in ("", "--rm=p", "--update=p", "--update-all", "--omit=dev", "--omit=peer",
                        "--no-package-lock", "--no-save", "--prefer-dedupe", "--legacy-peer-deps"):
            yield Case(f"ideal --quiet {options} --save", files=files), route()


    switches = ("--legacy-peer-deps", "--no-package-lock", "--before=2027-01-01",
                "--install-strategy=nested", "--install-strategy=shallow", "--install-strategy=hoisted",
                "--install-strategy=linked", "--strict-peer-deps", "--prefer-offline", "--prefer-online",
                "--no-save", "--prefix=./else", "--omit-lockfile-registry-resolved", "--save-type=optional",
                "--save-type=peerOptional", "--force --prefer-dedupe", "--user-agent=vnpm-arborist-test",
                "--save-bundle")
    for cmd in switches:
        for kind in ("peer", "optional", "chain"):
            yield Case(f"ideal --quiet --add=p {cmd} --save", files=SIMPLE), multiple(kind)
    for files in (lock(), lock(kind="devDependencies"), lock(kind="optionalDependencies")):
        for cmd in ("", "--add=p@1", "--update=p", "--rm=p", "--update-all", "--no-package-lock",
                    "--omit=dev", "--omit-lockfile-registry-resolved", "--package-lock-only"):
            yield Case(f"ideal --quiet --save {cmd}", files=files), route()
    for name in ("p", "@scope/p"):
        for cmd in ("--save", "--save --prefer-offline", "--dry-run", "--save-type=dev --save",
                    "--save --cache=../custom"):
            yield Case(f"ideal --quiet --add={name} {cmd}", files=SIMPLE), route(package(name))


def registry_pair(npm, item, root, normalize=None, retries=0, *, eager=False):
    i, (case, response) = item
    dest = root / f"registry-{i}"
    outputs, requests = [], []
    with Registry(response, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
        words = shlex.split(case.args) if isinstance(case.args, str) else case.args
        args = [*words, "--registry="+server.url, f"--fetch-retries={retries}"]
        files = {k: v.replace("{URL}", server.url) if isinstance(v, str) else v for k, v in case.files.items()}
        command = replace(case, args=args, files=files)
        js = ["node", *(["--no-lazy", "--single-threaded"] if eager else []), "--no-global-search-paths",
              npm / "workspaces/arborist/bin/index.js"]
        for label, cli in (("js", js),
                           ("lean", [BIN/"vnpm-arborist"])):
            start = len(server.requests)
            result = run(command, Path(td)/"fixture", cli, [server.server.server_port])
            result.archive(dest / label)
            (dest / label / "engine").write_text(shlex.join(map(str, cli)))
            (dest / label / "http").write_text(repr(server.requests[start:]))
            requests.append(server.requests[start:])
            if normalize is None:
                status, out, err, snapshot = Measured(result).normalize()
            else:
                status, out, err, snapshot = normalize(command, label, result)
            if any("/_cacache/index-v5/" in k for k in snapshot):
                snapshot = normalize_cache(snapshot, dest / label / "index",
                                           result.start // 10**6, result.end // 10**6, pacote=True, audit=True)
            outputs.append((status, out, err, snapshot))
        (dest / "case.txt").write_text(repr(command))
    issues = compare(*outputs)
    if requests[0] != requests[1]:
        issues.append(("http", *requests))
    return i, case, issues, *outputs


def online(npm, root, samples, normalize=None, retries=0, *, eager=False):
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        def run_one(item):
            engine = eager(item[1][0]) if callable(eager) else eager
            return registry_pair(npm, item, root, normalize, retries, eager=engine)

        return list(pool.map(run_one, enumerate(samples)))


def global_failure(npm, case, js, lean):
    """Verify the missing global lock and both complete diagnostics."""
    if js[:2] != (1, b"") or lean[:2] != (1, b"") or js[3] != lean[3]:
        raise AssertionError((js, lean))
    arb = str(npm / "workspaces/arborist").encode()
    ticks = (rb'\n    at process\.processTicksAndRejections \(node:internal/process/task_queues:\d+:\d+\)'
             if "--rm=p" in shlex.split(case.args) else b"")
    node = (rb'TypeError \[ERR_INVALID_ARG_TYPE\]: The "path" argument must be of type string '
            rb'or an instance of Buffer or URL\. Received null\n'
            rb'    at open \(node:internal/fs/promises:\d+:\d+\)\n'
            rb'    at writeFile \(node:internal/fs/promises:\d+:\d+\)\n'
            rb'    at Shrinkwrap\.save \(' + re.escape(arb) + rb'/lib/shrinkwrap\.js:1237:7\)\n'
            rb'    at ' + re.escape(arb) + rb'/bin/ideal\.js:11:23' + ticks)
    code = b" {\n  code: 'ERR_INVALID_ARG_TYPE'\n}\n"
    trace = re.search(b"\n(" + node + rb")" + re.escape(code) + rb"\Z", js[2])
    if trace is None:
        raise AssertionError(js[2])

    def prefix(stream, message):
        raw = message + code
        tail = b"".join(b"<pid> error " + line for line in raw.splitlines(keepends=True)) + raw
        if not stream.endswith(tail):
            raise AssertionError((stream, tail))
        return stream[:-len(tail)]

    if prefix(js[2], trace[1]) != prefix(lean[2], b"Error: Global trees have no lock metadata to save"):
        raise AssertionError((js[2], lean[2]))


def workspace(npm, case, dest, measured=Measured):
    """Run the unmodified command, then reconstruct both trees using explicit manifests."""
    js = ["node", "--no-global-search-paths", npm / "workspaces/arborist/bin/index.js"]
    dest.mkdir()
    (dest / "case.txt").write_text(repr(case))
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "outer" / "inner" / "fixture"
        root.parent.mkdir(parents=True)
        for label, command, target, count in (("js", js, "../../../p", 9),
                                               ("lean", [BIN / "vnpm-arborist"], "../p", 7)):
            result = run(case, root, command)
            result.archive(dest / label)
            (dest / label / "engine").write_text(shlex.join(map(str, command)))
            actual = measured(result).normalize()
            if actual[:2] != (0, f"resolved {count} deps in <time>s\n".encode()):
                raise AssertionError((case, label, actual))
            # Allow no differences in the graph or lock bytes from the same
            # JS resolver with the chosen paths declared without --add.
            docs = {}
            for key, spec in [("project/package.json", target), ("project/pkgs/b/package.json", "../../../p")]:
                doc = {**json.loads(case.files[key]), "dependencies": {"p": "file:" + spec}}
                docs[key] = json.dumps(doc)
            control = replace(case, args=case.args.replace("--add=../p", ""), files=case.files | docs)
            explicit = run(control, root, js)
            explicit.archive(dest / (label + "-explicit"))
            status, out, err, files = measured(explicit).normalize()
            if "--loglevel=info" in case.args:
                line = b"<pid> info   includeWorkspaceRoot: true,\n"
                if err.count(line) != 1:
                    raise AssertionError(err)
                err = err.replace(line, line + b"<pid> info   add: [ '../p' ],\n")
            for key, doc in docs.items():
                if files[key] != ("file", 0o644, doc.encode()):
                    raise AssertionError((key, files[key]))
                files[key] = ("file", 0o644, case.files[key].encode())
            issues = compare((status, out, err, files), actual)
            if issues:
                raise AssertionError((case, label, issues, dest))
            if "--save" in case.args:
                packages = json.loads(actual[3]["project/package-lock.json"][2])["packages"]
                if (packages["node_modules/p"] != {"resolved": target, "link": True}
                        or packages[""]["dependencies"] != {"p": "file:" + target}
                        or packages["pkgs/b"]["dependencies"] != {"p": "file:../../../p"}
                        or ("pkgs/b/node_modules/p" in packages) != (label == "js")):
                    raise AssertionError(packages)


def check_ideal(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="ideal-", dir=dest))
    direct, external = [], []
    for case in cases():
        mixed = "--workspaces=b --include-workspace-root --add=../p" in case.args
        (external if mixed else direct).append(case)
    tests = collect(npm, root, direct) + online(npm, root, list(web_cases()))
    stacks = 0
    for i, case, issues, js, lean in tests:
        if {"--global", "--save"} <= set(shlex.split(case.args)):
            global_failure(npm, case, js, lean)
            stacks += 1
        elif issues or js[0] or lean[0]:
            raise AssertionError((i, case, issues, js[0], lean[0], root))
    for i, case in enumerate(external):
        workspace(npm, case, root / f"external-{i}")
    print(f"Arborist ideal: {len(tests)-stacks} CLI matches, {stacks} global save failures "
          f"and {len(external)} workspace path differences checked independently. Raw logs at {root}.")
