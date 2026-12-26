"""Sibling file: packages with bins. Extend Arborist test/arborist/reify.js
('create link deps', 'bin links adding and removing', 'global') and rebuild.js
('rebuild bin links for all nodes if no nodes specified',
'rebuild bin links only for specified node', 'rebuild skip bin links',
'rebuild global top bin links').
Check the reservation order in arborist/rebuild.js and bin-links/lib/link-gently.js.
"""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from itertools import product
import json
from pathlib import Path
import tempfile

from check_archive import package_bytes
from check_bin_links import DOS, SCRIPT, executable
from check_cli import Case, fixture, snapshot, worker_count
from check_install_cli import sample, with_lock
from check_install_global import LIB
from check_ls import files
from check_reify import install, pair


BIN = "project/node_modules/.bin/"
LINKED = "install --install-strategy=linked"


def sibling(cmd, *, name="tool", source="tool", script="cli.js", body=SCRIPT,
            runnable=True, physical=None, links=None, first=False):
    app, *_ = sample()
    rel = "../" + source
    root = app if cmd == "add" else {**app, "dependencies": {name: "file:" + rel}}
    bins = {"first": "ok.js"} if first else {}
    pkg = executable(name, {**bins, "go": script})
    data = {**files({"": root}), source + "/package.json": json.dumps(pkg)}
    modes = []
    if first:
        data[source + "/ok.js"] = SCRIPT
        modes.append(source + "/ok.js")
    if body is not None:
        path = source + "/" + (physical or script)
        data[path] = body
        if runnable:
            modes.append(path)
    if cmd.startswith("ci"):
        data = with_lock(data, {**app, "lockfileVersion": 3, "requires": True, "packages": {
            "": root, rel: pkg, "node_modules/" + name: {"resolved": rel, "link": True}}})
    symlinks = dict(links or {})
    if cmd.startswith("rebuild"):
        symlinks["project/node_modules/" + name] = "../" * (2 + name.count("/")) + source
    if cmd == "add":
        cmd = f"install '{rel}'"
    return install(cmd + " --offline", data, links=symlinks, executable=tuple(modes))


def collisions():
    # A regular dependency reserves the destination before the links batch.
    # Two links compete by slot name, regardless of source name or manifest
    # order. Even a missing winner blocks the other package's script.
    app, *_ = sample()
    for (ext, local), regular, missing in product([("a", "z"), ("z", "a")], [False, True],
                                                  [None, "local", "sibling"]):
        external = executable(ext, {"go": "sibling.js", "other": "ok.js"})
        inner = executable(local, {"go": "local.js"})
        deps = {local: "file:l.tgz" if regular else "file:l", ext: "file:../x"}
        data = {**files({"": {**app, "dependencies": deps}}),
                "x/package.json": json.dumps(external), "x/ok.js": SCRIPT}
        modes = ("x/ok.js",)
        if missing != "sibling":
            data["x/sibling.js"] = SCRIPT
            modes += ("x/sibling.js",)
        winner = "local" if regular or local == "a" else "sibling"
        owner = local if winner == "local" else ext
        target = None if winner == missing else ("link", f"../{owner}/{winner}.js")
        for cmd in ["install", "rebuild"]:
            tree = dict(data)
            links = {}
            if cmd == "rebuild":
                links["project/node_modules/" + ext] = "../../x"
                if not regular:
                    links["project/node_modules/" + local] = "../l"
            if regular and cmd == "install":
                extra = {} if missing == "local" else {"package/local.js": DOS}
                tree["project/l.tgz"] = package_bytes(inner, extra=extra)
                # Use the normal lifecycle queue as well as --ignore-scripts.
                # All three manifests in this fixture have no scripts.
                yield Case("install --offline --no-audit --json", files=tree, executable=modes,
                           env={"UV_THREADPOOL_SIZE": "1"}), target
            else:
                slot = "project/node_modules/" + local if regular else "project/l"
                tree[slot + "/package.json"] = json.dumps(inner)
                if missing != "local":
                    tree[slot + "/local.js"] = DOS
            yield install(cmd + " --offline", tree, links=links, executable=modes), target


def cases():
    for name, source, script in [("tool", "tool", "cli.js"), ("@scope/tool", "tool space", "bin/a b.js")]:
        for cmd in ["install", "ci", "add", "update", "prune", "dedupe", "rebuild", "rebuild " + name,
                    "install --install-strategy=nested", "install --install-strategy=shallow",
                    LINKED, "ci --install-strategy=linked", "install --install-links"]:
            yield sibling(cmd, name=name, source=source, script=script), ("link", f"../{name}/{script}")
    for cmd in ["install", "ci", "add", "rebuild", LINKED]:
        yield sibling(cmd, body=None), None
    for cmd in ["install --no-bin-links", "ci --no-bin-links", "rebuild --no-bin-links",
                "install --dry-run", "install --package-lock-only"]:
        yield sibling(cmd, body=DOS, runnable=False), None
    # A copy is writable. Only the installed copy should be repaired.
    yield sibling("install --install-links", body=DOS, runnable=False), ("link", "../tool/cli.js")
    for cmd in ["install", "rebuild"]:
        # link-gently skips an identical link, so no repair is requested.
        yield sibling(cmd, body=DOS, runnable=False, links={BIN + "go": "../tool/cli.js"}), (
            "link", "../tool/cli.js")
        yield sibling(cmd, links={BIN + "go": "../old/cli.js"}), ("link", "../tool/cli.js")
        yield sibling(cmd, script="bin/absent.js", body=None), None
    yield from collisions()


def read_only_cases():
    for cmd, kind in product(["install", "ci", "add", "rebuild", LINKED], ["mode", "crlf"]):
        body = DOS if kind == "crlf" else SCRIPT
        case = sibling(cmd, body=body, runnable=kind == "crlf", first=True)
        yield case, "cli.js", "cli.js", body, b"Refusing to modify external executable"
    for cmd in ["install", "rebuild", LINKED]:
        yield (sibling(cmd, physical="real.js", links={"tool/cli.js": "real.js"}, runnable=False),
               "cli.js", "real.js", SCRIPT, b"Unsafe bin file")
        yield (sibling(cmd, script="bin/cli.js", physical="real/cli.js", links={"tool/bin": "real"},
                       runnable=False), "bin/cli.js", "real/cli.js", SCRIPT, b"Unsafe project directory")
    # Restore overwritten entries, in addition to removing newly created bins.
    for cmd in ["install", "ci", "rebuild"]:
        case = sibling(cmd, body=DOS, runnable=False, first=True, links={BIN + "first": "../old/cli.js"})
        case = replace(case, files={**case.files, BIN + "go": "old executable"})
        yield case, "cli.js", "cli.js", DOS, b"Refusing to modify external executable"
    # ci cleans the old destination even when its link text is already right.
    case = sibling("ci", body=DOS, runnable=False, links={BIN + "go": "../tool/cli.js"})
    yield case, "cli.js", "cli.js", DOS, b"Refusing to modify external executable"


def global_collisions():
    # The only linked global package is the explicitly selected project.
    # The first queue reserves run even with --force or a missing script.
    for rebuilding, missing, force, ignore in product([False, True], repeat=4):
        regular = executable("z", {"run": "bin.js"})
        data = {**files({"": executable("a", {"run": "bin.js"})}), "project/bin.js": SCRIPT}
        links = {}
        if rebuilding:
            cmd = "rebuild"
            links[LIB + "a"] = "../../../project"
            data[LIB + "z/package.json"] = json.dumps(regular)
            if not missing:
                data[LIB + "z/bin.js"] = SCRIPT
        else:
            cmd = "install ./z.tgz ."
            extra = {} if missing else {"package/bin.js": SCRIPT}
            data["project/z.tgz"] = package_bytes(regular, extra=extra)
        cmd += " -g --offline --no-audit --json"
        if force:
            cmd += " --force"
        if ignore:
            cmd += " --ignore-scripts"
        case = Case(cmd, files=data, links=links, dirs=("prefix/lib/node_modules",),
                    env={"UV_THREADPOOL_SIZE": "1"}, executable=("project/bin.js",))
        target = None if missing else ("link", "../lib/node_modules/z/bin.js")
        yield case, target, not missing and not force


def check_sibling_bins(npm, binary, isolated_env):
    matching = list(cases())
    refused = list(read_only_cases())
    globals_ = list(global_collisions())

    def initial(case):
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            fixture(case, Path(td), isolated_env)
            return snapshot(Path(td))

    def compare(item):
        i, (case, target) = item
        a, b = pair(npm, binary, isolated_env, case, f"sibling-{i}")
        if a != b or a[0] != 0 or a[3].get(BIN + "go") != target:
            raise AssertionError((case, target, a, b))
        if "x/ok.js" in case.files:
            # Suppress only the collision, never the non-conflicting bin.
            ext = json.loads(case.files["x/package.json"])["name"]
            if a[3].get(BIN + "other") != ("link", f"../{ext}/ok.js"):
                raise AssertionError(("unrelated sibling bin", case, a))

    def boundary(item):
        i, (case, script, physical, body, reason) = item
        before = initial(case)
        a, b = pair(npm, binary, isolated_env, case, f"sibling-read-only-{i}")
        # npm repairs the external script. vnpm must roll back the entire
        # transaction, including any bin created before the offending one.
        repaired = ("file", 0o755, body.replace("\r\n", "\n", 1).encode())
        if (a[0] or a[3].get("tool/" + physical) != repaired or
                a[3].get(BIN + "go") != ("link", "../tool/" + script) or
                ("tool/ok.js" in case.files and a[3].get(BIN + "first") != ("link", "../tool/ok.js")) or
                b[0] != 1 or b"EINSTALL" not in b[2] or reason not in b[2] or b[3] != before):
            raise AssertionError(("sibling bin write boundary", case, a, b, before))

    def global_bin(item):
        i, (case, target, conflict) = item
        a, b = pair(npm, binary, isolated_env, case, f"sibling-global-{i}")
        if not conflict:
            if a != b or a[0] != 0 or a[3].get("prefix/bin/run") != target:
                raise AssertionError(("global bin reservation", case, target, a, b))
            return
        # A real conflict still precedes the second queue. Both sides cache
        # the same tarball, but only npm leaves the first queue's changes.
        expected = initial(case)
        left = {"prefix/bin": ("dir",), "prefix/bin/run": target}
        if case.args.startswith("install "):
            cache = {k: v for k, v in a[3].items() if k.startswith("cache/")}
            if not any(k.startswith("cache/_cacache/content-v2/") and v[0] == "file" and
                       v[2] == case.files["project/z.tgz"] for k, v in cache.items()):
                raise AssertionError(("missing cached package", case, a))
            expected = {**expected, **cache}
            left[LIB + "a"] = ("link", "../../../project")
        else:
            left[LIB + "z/bin.js"] = ("file", 0o755, SCRIPT.encode())
        if (a[0] != 1 or b"EEXIST" not in a[2] or a[:3] != b[:3] or
                b[3] != expected or a[3] != {**expected, **left}):
            raise AssertionError(("global bin conflict", case, a, b, expected, left))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(matching)))
        list(pool.map(boundary, enumerate(refused)))
        list(pool.map(global_bin, enumerate(globals_)))
    print(f"Sibling bins: {len(matching)} CLI cases match (exit, streams and filesystem).")
    print(f"Sibling bins: {len(refused)} read-only differences checked with complete rollback.")
    conflicts = sum(conflict for _, _, conflict in globals_)
    print(f"Global bin queues: {len(globals_) - conflicts} match and {conflicts} conflict differences checked.")
