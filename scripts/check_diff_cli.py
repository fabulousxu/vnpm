"""lib/commands/diff.js and libnpmdiff under isolated project and cache roots."""

import hashlib
import json
from pathlib import Path
import shutil
import tempfile
from urllib.parse import unquote

from check_archive import encoded, package_bytes, tar_bytes
from check_cli import Case, fixture, snapshot
from check_tarball import package_route
from mock_registry import Registry, Reply, run_cli


def directories():
    files = {"project/package.json": '{"name":"base","version":"3.0.0","dependencies":{"p":"^1"}}'}
    for src, v in [("old", "1.0.0"), ("new", "2.0.0")]:
        prefix = "project/" + src + "/"
        pkg = {"name": "p", "version": v, "main": "lib/index.js", "bin": "cli.js"}
        files.update({prefix + name: data for name, data in {
            "package.json": json.dumps(pkg, indent=2) + "\n",
            "lib/index.js": "a\nb\n" + v + "\n1\n2\n3\nv=" + v + "\n4\n5\n",
            "lib/extra/" + src + ".js": "file " + src, "src/mode": "same bytes\n",
            "cli.js": "#!/usr/bin/env node\n", "bin.png": bytes(range(256)) + v.encode(),
            "README.md": " # A \t\n" if src == "old" else "# A\n",
            "LICENSE": "copyright\n", ".npmignore": "excluded\n", "excluded": src,
            ".hidden": src, "a.txt": b"abc\xef\xbf" if src == "old" else b"def",
        }.items()})
    return files


def archives():
    files = {}
    for src, v in [("old", "1.0.0"), ("new", "2.0.0")]:
        extra = {"package/a.sh": "echo " + src, "package/src/a.txt": "data " + src + "\n",
                 "package/image.png": b"binary" + src.encode()}
        files[f"project/{src}.tgz"] = package_bytes({"name": "p", "version": v}, extra=extra)
    return files


def local_cases():
    base = directories()
    tar = archives()
    for a, b, files in [("./old", "./new", base), ("old.tgz", "./new.tgz", tar),
                         ("file:old.tgz", "file:new", tar | base)]:
        for flags in ["", "--diff-name-only", "--diff-unified=0", "--diff-unified=1", "--diff-unified=20",
                      "--diff-ignore-all-space", "--diff-no-prefix", "--diff-dst-prefix=right/",
                      "--diff-src-prefix=LEFT --diff-dst-prefix=RIGHT", "--tag-version-prefix=release-",
                      "--diff-text", "--color=always", "--color=always --diff-no-prefix", "--json",
                      "--offline", "--silent", "package.json", "README.md lib", "./lib/", "'*.js'",
                      "'**/*.txt'", "'*.png'", "src/", "missing", "--diff-name-only '*.js'"]:
            yield Case(f"diff --diff={a} --diff={b} " + flags, files=files,
                       executable=("project/new/src/mode",) if "project/new/src/mode" in files else ()), Reply()
    for flags in ["", "--diff-name-only", "--json", "--ignore-scripts", "--no-color", "--allow-directory=none",
                  "--allow-directory=root", "--allow-directory=all", "--diff-unified=0"]:
        yield Case("diff --diff=./old " + flags, files=base), Reply()
    for flags in ["", "--json", "--allow-file=root", "--allow-file=none", "--offline"]:
        yield Case("diff --diff=./old.tgz --diff=./new.tgz " + flags, files=tar), Reply()
    for flags in ["--diff=./old --diff=./old", "--diff=./new --diff=.", "--diff=./old --diff=./nope",
                  "--diff=./nope --diff=./old", "--diff=./new --diff=./bad --json",
                  "--diff=./new --diff=./bad", "--diff=./old --diff=./new --diff=."]:
        yield Case("diff " + flags, files=base | {"project/bad/package.json": "bad"}), Reply()
    for flags in ["", "--json", "--silent", "--diff-name-only", "--color=always"]:
        yield Case("diff --diff=./old --diff=./new " + flags, files={
            k: v for k, v in base.items() if not k.endswith(".npmignore")
        } | {"project/old/.gitignore": "a.txt\n", "project/new/.gitignore": "bin.png\n"}), Reply()


def invalid_cases():
    for fs in [{}, {"project/package.json": "{}"}, {"project/package.json": "invalid"}]:
        for args in ["", "--diff=1", "--diff=1 --diff=2", "--diff=x.tgz", "--diff=git+file:///missing",
                     "--diff={URL}test.tgz", "--diff=./a --diff=./b --diff=./c", "--diff=bad@a@b"]:
            for flags in ["", " --json"]:
                yield Case("diff " + args + flags, files=fs), Reply()
    for arg in [".", "./old", "file:./new", "./absent"]:
        for flags in ["", "--json", "--offline", "--silent", "--ignore-scripts", "--allow-directory=root",
                      "--allow-directory=none"]:
            yield Case("cache add " + arg + " " + flags, files=directories()), Reply()


def registry_cases():
    base = directories()
    for args in ["", "--diff=1", "--diff=p@1", "--diff=p", "--diff=p --diff=./old",
                 "--diff=./old --diff=p@1", "--diff=@scope/p@1 --diff=./old",
                 "--diff=p@1 --diff=./old --allow-remote=none", "--diff=p@2",
                 "--diff=p --diff=1", "--diff=1 --diff=p", "--diff=1 --diff=1.0.0",
                 "--diff=p@1 --diff=q@1", "--diff=p@1 --diff=q@1 --diff-name-only"]:
        for flags in ["", " --json", " --offline"]:
            # Two packument cache lookups race before the first HTTP request
            # (or the first offline error). Keep checking the full sequence.
            env = {"UV_THREADPOOL_SIZE": "1"} if "--diff=q@1" in args else {}
            yield Case("diff " + args + flags, files=base, env=env), package_route()
    for flags in ["", "--json", "--allow-remote=none", "--allow-remote=root"]:
        yield Case("diff --diff={URL}file.tgz --diff=./new " + flags, files=base), package_route()
    for status in [404, 500]:
        yield Case("diff --diff=p@1", files=base), Reply({"error": "missing"}, status)
        yield Case("diff --diff=p@1", files=base), package_route(tar_status=status)


def release_files(name, version, directory="project", **fields):
    manifest = {"name": name, "version": version, **fields}
    files = {"package.json": json.dumps(manifest, indent=2) + "\n"}
    if name == "@npmcli/foo":
        files.update({"index.js": f'const version = "{version}"\n',
                      "a.js": f'const a = "a@{version}"\n', "b.js": f'const b = "b@{version}"\n'})
    if name == "bar":
        # A change away from both ends distinguishes the requested context size.
        files["index.js"] = "".join(f"{i}{version if i == 20 else ''}\n" for i in range(50))
    return {f"{directory}/{path}": data for path, data in files.items()}


def release_route(catalog):
    """Separate archives and digests for each name and version, with latest last."""
    archives = {}
    releases = {}
    for name, versions in catalog.items():
        releases[name] = {}
        for version in versions:
            path = f"/{name}/-/{name.split('/')[-1]}-{version}.tgz"
            data = tar_bytes(release_files(name, version, "package"))
            archives[path] = data
            releases[name][version] = (path, "sha512-" + encoded(hashlib.sha512(data).digest()))

    def serve(url, method, path, headers, body):
        if path in archives:
            return Reply(archives[path])
        name = unquote(path.removeprefix("/"))
        if name not in releases:
            raise AssertionError(("unexpected diff request", method, path))
        packages = {v: {"name": name, "version": v, "dist": {"tarball": url + source[1:], "integrity": sri}}
                    for v, (source, sri) in releases[name].items()}
        return Reply({"name": name, "dist-tags": {"latest": catalog[name][-1]}, "versions": packages})

    return serve


def project_cases():
    # test/lib/commands/diff.js: single spec, file filtering, missing project and workspaces.
    scoped = release_files("@npmcli/foo", "1.0.0")
    remote = release_route({"@npmcli/foo": ["0.1.0"]})
    for flags in ["", "--diff=@npmcli/foo", "--diff=@npmcli/foo@0.1.0", "--diff=@npmcli/foo@~0.1.0",
                  "--diff=0.1.0", "--diff=0.1.0 ./a.js ./b.js"]:
        yield Case("diff " + flags, files=scoped), remote
    # Stop prefix discovery in the fixture without supplying a root manifest.
    for spec in ["bar", "@npmcli/foo@1.0.0"]:
        yield Case("diff --diff=" + spec, dirs=("project/node_modules",)), release_route({})
    project = release_files("my-project", "1.0.0")
    yield Case("diff --diff=bar@1.0.0", files=project), release_route({"bar": ["1.0.0"]})
    unnamed = {"project/package.json": json.dumps({"version": "1.0.0"}, indent=2) + "\n"}
    yield Case("diff --diff=bar", files=unnamed), release_route({"bar": ["2.2.2"]})
    declared = release_files("my-project", "1.0.0", dependencies={"bar": "^1.0.0"})
    yield Case("diff --diff=bar", files=declared), Reply({"error": "missing"}, 404)

    members = ["workspace-" + k for k in "abc"]
    files = release_files("workspaces-test", "1.2.3", workspaces=members)
    for name in members:
        files.update(release_files(name, "1.2.3-" + name[-1], "project/" + name))
    remote = release_route({name: ["2.0.0-" + name[-1]] for name in members})
    for flags in ["--workspaces", "-w workspace-a"]:
        yield Case("diff " + flags, files=files), remote


def installed_cases():
    root = release_files("my-project", "1.0.0", dependencies={"bar": "^1.0.0"})
    installed = root | release_files("bar", "1.0.0", "project/node_modules/bar")
    remote = release_route({"bar": ["1.0.0", "1.8.0", "2.0.0"], "bar-fork": ["2.0.0"]})
    for args in ["bar", "bar@2.0.0", "bar@2.0.0 --diff=bar", "bar --diff=bar@2.0.0",
                 "bar --diff=2.0.0", "bar --diff=bar-fork", "bar-fork --diff=bar"]:
        yield Case("diff --diff=" + args, files=installed), remote
    both = release_files("my-project", "1.0.0", dependencies={"bar": "^1", "bar-fork": "^1"})
    for name in ["bar", "bar-fork"]:
        both.update(release_files(name, "1.0.0", "project/node_modules/" + name))
    yield Case("diff --diff=bar --diff=bar-fork", files=both), release_route({})
    newer = root | release_files("bar", "2.0.0", "project/node_modules/bar")
    yield Case("diff --diff=1.0.0 --diff=bar", files=newer), remote

    # Pick the incoming edge of a transitive dependency, even when latest is newer.
    transitive = (root | release_files("bar", "1.0.0", "project/node_modules/bar", dependencies={"lorem": "^2"})
                  | release_files("lorem", "2.0.0", "project/node_modules/lorem"))
    yield Case("diff --diff=lorem", files=transitive), release_route({"lorem": ["2.2.2", "3.0.0"]})
    global_tree = (release_files("my-project", "1.0.0", dependencies={"lorem": "^3.0.0"})
                   | release_files("lorem", "3.0.0", "project/node_modules/lorem")
                   | release_files("lorem", "2.0.0", "prefix/lib/node_modules/lorem"))
    yield Case("diff -g --diff=lorem", files=global_tree), release_route({"lorem": ["1.0.0"]})


def inventory_failure_cases():
    # Global lookup scans prefix/lib. Leave it absent, but keep a valid
    # prefix manifest so the single-spec fallback can pack that directory.
    remote = release_route({"lorem": ["1.0.0", "2.0.0", "2.2.2"]})
    prefix = release_files("lorem", "2.0.0", "prefix")
    yield Case("diff -g --diff=lorem", files=prefix), remote

    # Two workspaces with the same name make loadActual fail. Even the installed
    # lorem@9 must now be ignored. Comparing two registry releases can
    # finish, while packing the invalid directory must report the conflict.
    conflicts = (release_files("lorem", "2.0.0", workspaces=["pkgs/*"])
                 | release_files("lorem", "9.0.0", "project/node_modules/lorem")
                 | release_files("dup", "1.0.0", "project/pkgs/a")
                 | release_files("dup", "1.0.0", "project/pkgs/b"))
    for args in ["1.0.0 --diff=lorem@2.0.0", "1.0.0 --diff=lorem", "lorem", "lorem --json"]:
        yield Case("diff --diff=" + args, files=conflicts, env={"UV_THREADPOOL_SIZE": "1"}), remote


def version_cases():
    # Both packument lookups start concurrently. Use the same scheduling
    # control as registry_cases and compare the entire request sequence.
    env = {"UV_THREADPOOL_SIZE": "1"}
    empty = ("project/node_modules",)
    remote = release_route({"bar": ["1.0.0", "1.5.0", "2.0.0", "2.2.2", "3.0.0"], "bar-fork": ["2.0.0"]})
    for a, b in [("bar@1.0.0", "bar@^2.0.0"), ("bar@1.0.0", "2.0.0"), ("bar@1.0.0", "bar-fork"),
                 ("1.0.0", "bar@2.0.0"), ("bar", "bar@2.0.0")]:
        yield Case(f"diff --diff={a} --diff={b}", dirs=empty, env=env), remote
    yield Case("diff --diff=1.0.0 --diff=2.0.0", files={"project/package.json": '{"name":"bar"}'}, env=env), remote
    for flags in ["--diff-name-only", "--diff-unified=5 --diff-ignore-all-space --diff-text "
                  "--diff-src-prefix=bar/ --diff-dst-prefix=foo/"]:
        yield Case("diff --diff=bar@2.0.0 --diff=bar@3.0.0 " + flags, dirs=empty, env=env), remote
    remote = release_route({"bar": ["1.0.0", "1.5.0", "2.0.0"], "bar-fork": ["2.0.0"]})
    for args in ["1.0.0 --diff=bar", "bar --diff=^1.0.0"]:
        yield Case("diff --diff=" + args, dirs=empty, env=env), remote
    for files in [{}, release_files("my-project", "1.0.0")]:
        yield Case("diff --diff=bar --diff=bar-fork", files=files, dirs=empty, env=env), remote


def cases():
    yield from local_cases()
    yield from invalid_cases()
    yield from registry_cases()
    yield from more_cases()
    yield from project_cases()
    yield from installed_cases()
    yield from version_cases()
    yield from inventory_failure_cases()


def more_cases():
    base = directories()
    for flags in ["--diff-unified=-1", "--diff-unified=foo", "--diff-unified=0 --color=always",
                  "--tag-version-prefix=''", "--color=always --diff-ignore-all-space", "--diff-name-only --json",
                  "--no-unicode", "--diff-no-prefix --diff-name-only", "--diff-src-prefix= --diff-dst-prefix="]:
        yield Case("diff --diff=./old --diff=./new " + flags, files=base), Reply()
    for name in ["p", "@scope/p"]:
        location = "project/node_modules/" + name + "/"
        sample = base | {
            "project/package.json": json.dumps({"name": "base", "version": "1.0.0", "dependencies": {name: "^1"}}),
            location + "package.json": json.dumps({"name": name, "version": "1.0.1",
                "scripts": {"prepare": "exit 72"}, "files": []}),
            location + "a.js": "a", location + "dir/child": "test", location + "a.css": "",
            location + "node_modules/x/package.json": "{}", location + "dir/other": "fixture",
            location + "readme.txt": "doc", location + "b.js": "b", location + ".npmignore": "*",
        }
        for flags in ["", "--json", "--diff-name-only", "--offline"]:
            for extra in ["", "@1", " --diff=./new", "@* --diff=1", " --diff=./node_modules/" + name]:
                args = f"diff --diff={name}{extra} {flags}"
                yield Case(args, files=sample), package_route()
    ws = base | {"project/package.json": '{"name":"base","version":"1.1.0","workspaces":["old","new"]}',
                 "project/old/package.json": '{"name":"a","version":"1.0.0"}',
                 "project/new/package.json": '{"name":"b","version":"2.0.0"}'}
    for scope in ["-w a", "-w new", "--workspaces", "-w missing", "-w a --include-workspace-root"]:
        for flags in ["", "--diff=./new", "--diff=./old --diff=./new", "--diff=1"]:
            # libnpmdiff reads both manifests with Promise.all. Each
            # workspace has neither child, so keep the first ENOENT
            # deterministic without obscuring any path in the comparison.
            dual = flags == "--diff=./old --diff=./new" and scope != "-w missing"
            env = {"UV_THREADPOOL_SIZE": "1"} if dual else {}
            yield Case(f"diff {scope} {flags} --diff-name-only", files=ws, env=env), package_route()
    for opts in ["", "--diff=1", "--diff=../new", "--diff=../new --diff=."]:
        yield Case("diff " + opts, files=ws, cwd="project/old"), package_route()
    for store in [False, True]:
        for algo in ["sha1", "sha256", "sha512", None]:
            yield Case("diff --diff=p@1 --diff=./old", files=base), package_route(algo, store=store)
    for flags in ["--diff=p", "--diff=./old --diff=p", "--diff=p@1 --diff=./old",
                  "--diff=./old --diff=p@1 --allow-remote=none"]:
        yield Case("diff " + flags, files=base), package_route(notice=True)
    for cmd in ["diff --diff=./old --diff=./new", "diff --diff=./new --diff=./old"]:
        patched = {"name": "p", "version": "1.0.0", "files": ["lib", "patches"],
                   "patchedDependencies": {"dep": "./patches/first.patch"}}
        yield Case(cmd, files=base | {"project/old/package.json": json.dumps(patched),
            "project/old/patches/first.patch": "excluded", "project/old/patches/data": "included"}), Reply()
        yield Case(cmd, files=base | {"project/old/package.json": '{"name":"p","version":"1.0.0","scripts":{"prepare":"exit 72"}}'},
                   env={"npm_config_ignore_scripts": "true"}), Reply()
        yield Case(cmd, files=base, links={"project/old/log": "../new/cli.js"}), Reply()

    for scope in ["-w a", "-w new", "--workspaces", "-w a --include-workspace-root"]:
        for first, second in [("new", "old"), ("old", "old"), ("new", "new")]:
            env = {"UV_THREADPOOL_SIZE": "1"} if first != second else {}
            args = f"diff {scope} --diff=./{first} --diff=./{second} --diff-name-only"
            yield Case(args, files=ws, env=env), package_route()


def check_integrity_boundary(npm, binary, isolated_env):
    """libnpmdiff re-fetches a resolved tarball URL without the registry digest."""
    case = Case("diff --diff=p@1 --diff=./old --diff-name-only", files=directories())
    data = package_bytes({"name": "p", "version": "1.0.0", "funding": "https://fund.invalid/p"})
    for algo in ["sha1", "sha256", "sha512"]:
        def sri(body):
            return algo + "-" + encoded(hashlib.new(algo, body).digest())

        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp, Registry(package_route(algo, valid=False)) as server:
            root = Path(tmp) / "fixture"
            root.mkdir()
            fixture(case, root, isolated_env)
            initial = snapshot(root)
            shutil.rmtree(root)
            original = run_cli(server, root, case, ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"],
                               isolated_env)
            expected = b"package.json\n.hidden\nLICENSE\nsrc/mode\ncli.js\nlib/index.js\nlib/extra/old.js\nREADME.md\nbin.png\na.txt\n"
            if original.code != 0 or original.stdout != expected or original.stderr:
                raise AssertionError(("npm diff content", original.code, original.stdout, original.stderr))
            if [r[1] for r in original.requests] != ["/p", "/p/-/p-1.0.0.tgz"]:
                raise AssertionError(("npm diff requests", original.requests))
            if not any("/index-v5/" in k and v[0] == "file" and b"pacote:tarball:file:" in v[2]
                       for k, v in original.files.items()):
                raise AssertionError("expected npm to pack the local side")
            shutil.rmtree(root)
            checked = run_cli(server, root, case, [binary], isolated_env)
            want, got = sri(b"mismatch"), sri(data)
            url = server.url + "p/-/p-1.0.0.tgz"
            warn = f"npm warn tarball tarball data for {url} ({want}) seems to be corrupted. Trying again.\n"
            message = (warn * 2 + "npm error code EINTEGRITY\n" +
                       f"npm error {want} integrity checksum failed when using {algo}: wanted {want} but got {got}. ({len(data)} bytes)\n" +
                       "npm error Log files were not written due to the config logs-max=0\n")
            if checked.result() != (1, b"", message.encode(), initial, original.requests + [original.requests[-1]]):
                raise AssertionError(("diff integrity", algo, checked.code, checked.stdout, checked.stderr,
                                      initial.keys() ^ checked.files.keys(), checked.requests))
    print("Diff: 3 incorrect registry digest cases checked separately, rejected before cache writes.")
