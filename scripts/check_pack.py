"""Pack command and libnpmpack against local, script-only, isolated fixtures."""

from concurrent.futures import ThreadPoolExecutor
import json

from check_archive import package_bytes, tar_bytes
from check_cli import Case, worker_count
from check_ls import files
from offline_pair import pair as raw_pair

ROOT = {"name": "@org/pkg", "version": "1.2.3"}
SUB = {"name": "bee", "version": "2.0.1"}
TAR = "project/org-pkg-1.2.3.tgz"


def pair(npm, binary, isolated_env, case, index):
    return raw_pair(npm, binary, isolated_env, case, index, cache_label="pack-raw")


def pack(cmd="", pkg=ROOT, extra=None, **kw):
    data = files({"": pkg, "sub": SUB}) | {"project/FOO": "upper", "project/a": "content"}
    return Case("pack " + cmd, files=data | (extra or {}), env={"UV_THREADPOOL_SIZE": "1"}, **kw)


def local_cases():
    # test/lib/commands/pack.js — filenames, output buffering and local files.
    for flags in ("", "--dry-run", "--json", "--dry-run --json", "--silent", "--color=always",
                  "--loglevel=warn", "--no-unicode", "--ignore-scripts", "--allow-directory=none"):
        for args in ("", ".", "./sub", "./sub .", ". ./sub", "./sub ./sub", ". .", "file:sub"):
            yield pack(f"{args} {flags}")
    for flags in ("", "--json", "--silent", "--dry-run", "--json --dry-run"):
        for name in ("simple", "@s/p", "p-1", "foo/bar/baz", "a@b", "../b/x", "a\\b", "a b"):
            yield pack(flags, ROOT | {"name": name})
        for v in ["bad", "1/../x", "v2.0.0+build.1", 12]:
            yield pack(flags, ROOT | {"version": v})
        for pkg in ({}, {"name": "p"}, {"version": "1"}, {"name": 7, "version": "42"},
                    {"name": "p", "version": ""}, ROOT | {"_id": "not-the-id"}):
            yield pack(flags, pkg)
        for dest in ("out", "missing", "a", "../target", "./out/./test/.."):
            yield pack(flags + " --pack-destination=" + dest, dirs=("project/out", "target"))
        yield pack(flags, dirs=(TAR,))
        yield pack(flags, extra={TAR: "existing"})
        yield pack(flags, extra={TAR: "replace"}, executable=(TAR,))
        for args in ("./missing", "./sub/package.json", "./sub . ./missing", "./bad .", ". ./bad",
                     "./sub --workspaces", "./sub -w gone", "--workspaces", "./sub . -w gone"):
            yield pack(f"{args} {flags}", extra={"project/bad/package.json": "{broken"})
        for args in ("./sub ./missing", "./sub .", ". ./sub"):
            yield pack(f"{args} {flags}", {"name": "incomplete"}, {"project/sub/package.json":
                       json.dumps(SUB | {"scripts": {"prepack": "echo executed > calls"}})})


def file_cases():
    # libnpmpack — a file spec has no hooks and its bytes are never repacked.
    pkg = ROOT | {"scripts": {"prepack": "exit 41", "prepare": "exit 42", "postpack": "exit 43"}}
    for gzip in (True, False):
        archives = {"project/a.tgz": package_bytes(pkg, gzip, {"package/etc": bytes(range(256))}),
                    "project/b.tgz": package_bytes(SUB, gzip),
                    "project/x.tgz": package_bytes({}, gzip),
                    "project/links.tgz": tar_bytes({"package/": None, "package/package.json": json.dumps(pkg),
                        "package/node_modules/@org/bee/package.json": json.dumps(SUB)}, gzip,
                        links={"package/alias": "package.json"})}
        for flags in ("", "--dry-run", "--json", "--allow-file=root", "--allow-file=none", "--silent"):
            for args in ("a.tgz", "./b.tgz", "./a.tgz ./b.tgz", "links.tgz", "x.tgz", "./missing.tgz",
                         "file:./b.tgz ./sub", "./sub ./x.tgz", "./a.tgz ./a.tgz"):
                yield pack(f"{args} {flags}", extra=archives)


EVENTS = ("prepack", "prepare", "postpack")
TRACE = """printf '%s\\n' "$npm_lifecycle_event $npm_package_name $npm_package_version $npm_package_from $npm_package_resolved $npm_package_integrity $npm_config_foreground_scripts $npm_command" """
CALL = 'echo "$npm_lifecycle_event" >> calls'


def script_cases():
    # prepack/prepare change the files that ship. postpack sees the digest,
    # even in dry-run mode, and can fail after a successful file write.
    for flags in ("", "--json", "--dry-run", "--silent", "--no-foreground-scripts",
                  "--foreground-scripts", "--no-foreground-scripts --json", "--ignore-scripts"):
        for body in [TRACE, CALL, "echo ok && echo warn >&2"]:
            pkg = ROOT | {"scripts": dict.fromkeys(EVENTS, body)}
            yield pack(flags, pkg)
            yield pack("./sub . " + flags, pkg, files({"sub": SUB | {"scripts": pkg["scripts"]}}))
        for event in EVENTS:
            for failure in ("exit 9", "echo output; echo error >&2; exit 11", "kill -TERM $$"):
                scripts = dict.fromkeys(EVENTS, CALL) | {event: failure}
                yield pack(flags, ROOT | {"scripts": scripts})
        yield pack(flags, ROOT | {"scripts": dict.fromkeys(EVENTS, "echo ok")},
                   {"project/.npmrc": "foreground-scripts=false\n"})
        for ev in ("prepack", "prepare"):
            for fresh in [SUB, SUB | {"scripts": dict.fromkeys(EVENTS, CALL)},
                          ROOT | {"files": ["a"]}, ROOT | {"bin": "FOO"}]:
                scripts = dict.fromkeys(EVENTS, TRACE) | {ev: "printf '%s' '" + json.dumps(fresh) + "' > package.json"}
                yield pack(flags, ROOT | {"scripts": scripts})


def workspace_cases():
    root = ROOT | {"workspaces": ["sub", "members/*"]}
    members = files({"members/a": {"name": "a", "version": "2"},
                     "members/b": {"name": "b", "version": "3"}})
    members |= {"project/members/a/x": "x", "project/members/a/y": "y",
                "project/members/b/y": "two", "project/sub/x": "sub"}
    for extra in [{}, {"project/.gitignore": "x\n", "project/members/.npmignore": "y\n"},
                  {"project/.npmignore": "y\n", "project/.gitignore": "x\n",
                   "project/members/a/.gitignore": "x\n", "project/members/b/.npmignore": "!y\n"}]:
        for flags in ["", "--json", "--json --dry-run", "--dry-run --no-unicode"]:
            for args in ["--workspaces", "-ws", "-w bee", "-w a -w b", "-w members",
                         "-w a --include-workspace-root", "--workspaces --include-workspace-root",
                         "--workspaces ./sub", ". . --workspaces", "-w a . ./sub", "-w missing", ""]:
                yield pack(args + " " + flags, root, members | extra)
            for args in ("", "--no-workspaces", "--workspaces", "../../sub"):
                yield pack(args + " " + flags, root, members | extra, cwd="project/members/a")


def directory_cases():
    # test/lib/commands/pack.js: dry-run with directory restrictions, then
    # workspace selection by a single dot versus the absolute project root.
    for policy in ("none", "root"):
        case = pack("--dry-run --allow-directory=" + policy, {"name": "test-package", "version": "1.0.0"})
        yield case, ["test-package-1.0.0.tgz"], []
    names = ["workspace-a", "workspace-b"]
    data = files({"": {"name": "workspaces-test", "version": "1.0.0", "workspaces": names},
                  **{name: {"name": name, "version": "1.0.0"} for name in names}})
    for arg, expected in [(".", names), ("{BASE}/project", ["workspaces-test"])]:
        case = Case("pack --workspaces --no-include-workspace-root " + arg, files=data)
        archives = [name + "-1.0.0.tgz" for name in expected]
        yield case, archives, ["project/" + filename for filename in archives]


def bundle_cases():
    # gatherBundles as observed by logTar, plus libnpmpack's override check.
    from check_bundles import trees, contents, pkg
    for tree, links in trees():
        data = {"project/" + k: v for k, v in contents(tree, "data").items()}
        symlinks = {"project/" + k: v for k, v in links.items()}
        for flags in ("--dry-run", "--json", "--silent"):
            yield Case("pack " + flags, files=data, links=symlinks)
    app = ROOT | {"dependencies": {"foo": "1.0.0"}, "scripts": {"prepack": CALL}}
    deps = {"node_modules/foo": pkg("foo", dependencies={"baz": "^1.0.0", "bar": "^1.0.0"}),
            "node_modules/foo/node_modules/bar": pkg("bar", version="2.0.0"),
            "node_modules/foo/node_modules/baz": pkg("baz", version="3.0.0"),
            "node_modules/dev": pkg("dev", ["bar"])}
    for flags in ["", "--json", "--silent", "--dry-run", "--ignore-scripts"]:
        for props in [{"bundleDependencies": ["foo"]}, {"bundledDependencies": ["foo"]},
                      {"bundleDependencies": True}, {"bundleDependencies": ["dev"]}, {}]:
            for overrides in ({"bar": "2.0.0"}, {"baz": "3.0.0", "bar": "2.0.0"},
                              {"unused": "2"}, {"foo": "9.9.9"}, {}):
                yield pack(flags, app | props | {"overrides": overrides}, files(deps))


def selection_cases():
    items = {"project/.gitignore": "x\n", "project/x": "git", "project/y": "npm",
             "project/source/data": "folder", "project/bin.js": "bin", "project/README": "docs",
             "project/package-lock.json": "{}", "project/log.patch": "patch",
             "project/LICENSE": "local", "project/界" + "x"*120: bytes(range(256))}
    props = [{"files": ["a", "FOO"]}, {"files": ["source", "!source/data"], "bin": "./bin.js"},
             {"patchedDependencies": {"p@1": "log.patch"}, "files": ["log.patch", "y"]},
             {"patchedDependencies": {"p@1": "log.patch"}}, {"main": "source/data", "files": []},
             {"files": ["*.js", "x", "y"]}, {}]
    for controls in [{}, {"project/.npmignore": "y\n"}]:
        for flags in ["", "--dry-run", "--silent", "--json", "--color=always",
                      "--global-ignore-file=../ignore"]:
            for prop in props:
                yield pack(flags, ROOT | prop, items | controls | {"ignore": "a\ny\n"},
                           executable=("project/y",), links={"project/SYM": "y"})


def extension_cases():
    for src in ["exports.transformManifest = m => m",
                "exports.transformManifest = m => { require('fs').appendFileSync('called', m.name); return m }",
                "exports.transformManifest = m => ({name:'bad'})", "throw Error('bad')", ""]:
        for flags in ("", "--json", "--dry-run", "--silent"):
            for props in [{}, {"bundleDependencies": ["n"]}]:
                yield pack(flags, ROOT | props | {"dependencies": {"n": "*"}},
                           {"project/.npm-extension.cjs": src} | files({"node_modules/n": SUB | {"name": "n"}}))


def cases():
    yield from local_cases()
    yield from file_cases()
    yield from script_cases()
    yield from workspace_cases()
    yield from bundle_cases()
    yield from selection_cases()
    yield from extension_cases()
    for flags in ["", "--silent", "--json", "--dry-run", "--color=always"]:
        for value in ("a", "ab", "FOO", "", 0, 1, {}, False, True, [17], [None]):
            yield pack(flags, ROOT | {"files": value})


def check_boundaries(npm, binary, isolated_env):
    # Only a synthetic sibling can be reached via these links.
    for i, flags in enumerate(["", "--json", "--silent"]):
        for parent in (False, True):
            target = "other/org-pkg-1.2.3.tgz"
            links = {"project/out": "../other"} if parent else {TAR: "../" + target}
            c = pack(flags + (" --pack-destination=out" if parent else ""),
                     extra={target: "unchanged"}, links=links)
            a, b = pair(npm, binary, isolated_env, c, f"links-{parent}-{i}")
            if (a[0] != 0 or b[0] != 1 or a[3][target][2][:2] != b"\x1f\x8b" or
                    b[3][target] != ("file", 0o644, b"unchanged") or
                    a[3] != b[3] | {target: a[3][target]} or
                    (flags != "--silent" and b"EPACKUNSAFE" not in b[2])):
                raise AssertionError(("unsafe pack output", c, a, b))
        for option in ("--ignore-extension", "--ignore-scripts"):
            module = """exports.transformManifest = m => {
                require('fs').appendFileSync('../marker', m.name); return m
            }"""
            c = pack(flags + " " + option, extra={"project/.npm-extension.cjs": module}
                     | files({"node_modules/n": SUB | {"name": "n"}}))
            a, b = pair(npm, binary, isolated_env, c, f"ignore-{option}-{i}")
            if (a[0] or a[:3] != b[:3] or "marker" in b[3] or
                    a[3] != b[3] | {"marker": ("file", 0o644, b"n")}):
                raise AssertionError(("disabled pack module", c, a, b))
    print("Pack guards: 6 link targets preserved and 6 disabled module invocations prevented.")


def check_pack(npm, binary, isolated_env):
    from mock_registry import compare_results

    def check(item):
        i, case = item
        a, b = pair(npm, binary, isolated_env, case, i)
        compare_results(f"pack {i} {case.args}", a, b)

    rows = list(cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check, enumerate(rows)))
    print(f"Pack: {len(rows)} local CLI cases match (exit, streams, archive bytes, cache and files).")
    directories = list(directory_cases())
    for i, (case, names, archives) in enumerate(directories):
        a, b = raw_pair(npm, binary, isolated_env, case, f"dir-{i}", cache_label="pack-raw", expand_base=True)
        compare_results(f"pack directory {i} {case.args}", a, b)
        written = sorted(path for path in b[3] if path.endswith(".tgz"))
        if b[:2] != (0, "".join(name + "\n" for name in names).encode()) or written != archives:
            raise AssertionError((case.args, b[:3], written, names, archives))
    print(f"Pack: {len(directories)} directory and workspace output checks match.")
    check_boundaries(npm, binary, isolated_env)
    # Keep the exact reproducer in the default suite with VM defaults
    # as well. Both gzip and plain tar cases must match with both engines.
    controls = [c for c in file_cases() if c.args=="pack ./a.tgz ./b.tgz --dry-run"]
    if len(controls)!=2:
        raise AssertionError("missing local archive controls")
    for i,case in enumerate(controls):
        a,b = raw_pair(npm,binary,isolated_env,case,f"control-{i}",cache_label="pack-raw",default_engine=True)
        compare_results(f"pack VM control {i}",a,b)
    print("Pack VM controls: gzip and plain archive cases match with default Node flags too.")
