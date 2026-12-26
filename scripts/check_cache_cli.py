"""npm test/lib/commands/cache.js. Generate real, independent cacache fixtures."""

import json
from pathlib import Path
import tempfile

import check_cache
from check_cli import Case, snapshot
from check_completion import candidate


def populated(npm, env):
    reg = "https://registry.npmjs.org/"
    private = "https://mirror.invalid/"
    body = {
        reg + "a": "bad json",
        reg + "a/-/a-1.2.0.tgz": "v1",
        reg + "a/-/a-2.0.0.tgz": "v2",
        reg + "a/-/a-2.0.0-beta.tgz": "pre",
        reg + "a/-/a-1.0.0.tar.gz": "other",
        reg + "aa/-/aa-0.4.0.tgz": "aa",
        reg + "b": '{"versions":"nope"}',
        reg + "b/-/b-1.0.0.tgz": "b",
        reg + "a.b": "{}",
        reg + "aXb": "{}",
        reg + "aXb/-/aXb-1.0.0.tgz": "dots",
        reg + "@org%2fp": '{"versions":{"3.0.0":{}}}',
        reg + "@org/p/-/@org/p-3.0.0.tgz": "scoped",
        reg + "@org/p/-/p-5.0.0.tgz": "scoped2",
        reg + "@org/a/-/a-1.2.0.tgz": "other a",
        private + "p": json.dumps({"versions": {
            "1.0.0": {"dist": {"tarball": private + "one/"}},
            "1.3.0": {"dist": {"tarball": private + "missing"}},
            "2.0.0": {"dist": {"tarball": private + "two"}},
            "2.1.0-pre": {"dist": {"tarball": private + "beta"}},
            "3.0.0": {"dist": {}}, "3.0.1": {}, "broken": {},
        }}),
        private + "one/": "1",
        private + "two": "2",
        private + "beta": "beta",
    }
    with tempfile.TemporaryDirectory(dir=npm.parent) as d:
        root = Path(d) / "cache" / "_cacache"
        commands = [check_cache.put("make-fetch-happen:request-cache:" + path, data.encode(), time=42)
                    for path, data in body.items()]
        commands += [check_cache.put("other:key", b"misc", time=43),
                     check_cache.put("remove", b"rem", time=44),
                     dict(op="forget", key="remove", time=45)]
        check_cache.run(npm, env, None, root, commands)
        files = {}
        dirs = []
        for key, item in snapshot(Path(d)).items():
            if item[0] == "file":
                files[key] = item[-1].decode()
            else:
                dirs.append(key)
        return files, tuple(dirs)


def npx_files():
    base = "cache/_npx/"
    files = {base + "abc/package.json": "{", base + "abcd/package.json": "{}",
             base + "ac/node_modules/empty": "", base + "nondir": "file"}
    for key, specs in [("def", ["a", "@org/p@^2"]), ("def2", None), ("ff", ["missing"]),
                       ("ed", ["file:../other"]), ("12", []), ("2", ["a"])]:
        pkg = {"dependencies": {"a": "^1.0.0", "@org/p": "^2", "d": "file:../other"}}
        if specs is not None:
            pkg["_npx"] = {"packages": specs}
        lock = {"lockfileVersion": 3, "packages": {
            "": pkg, "node_modules/a": {"version": "1.2.3"},
            "node_modules/@org/p": {"version": "2.1.0"},
            "node_modules/d": {"link": True, "resolved": "../other"},
            "../other": {"name": "d", "version": "0.0.1"},
        }}
        files[base + key + "/package.json"] = json.dumps(pkg)
        files[base + key + "/package-lock.json"] = json.dumps(lock)
    return files


def linked_entry():
    # test/lib/commands/cache.js "valid entry with a link dependency".
    # The legacy lock records ../some-other-loc, while the disk symlink
    # points inside the cache entry. Check which path is actually printed.
    path = "cache/_npx/link123/"
    app = {"name": "link-package", "version": "1.0.0"}
    pkg = {**app, "dependencies": {"linked-dep": "file:./some-other-loc"}}
    lock = {**app, "dependencies": {"linked-dep": {"version": "file:../some-other-loc"}}}
    data = {path + "package.json": json.dumps(pkg), path + "package-lock.json": json.dumps(lock),
            path + "some-other-loc/package.json": json.dumps({"name": "linked-dep", "version": "1.0.0"})}
    for flags in ["", " --json", " --color=always"]:
        yield Case("cache npx info link123" + flags, files=data,
                   links={path + "node_modules/linked-dep": "../some-other-loc"})


def cases(npm, env):
    files, dirs = populated(npm, env)
    for query in ["", "a", "aa", "a a aa", "a@1.2.0", "a@^1", "a@2.0.0-beta", "a@*", "a@>1.2",
                  "a@2 a@^1", "b", "b@1", "@org/p", "@org/p@3", "p", "p@^1", "p@2", "p@3",
                  "p@2.1.0-pre", "p@1.3", "p a b", "a --json", "a --silent", "--color=always",
                  "nonexistent", "p@latest", "a@foo b --json", "'a@bad tag'", "@bad", "file:../foo",
                  "other:key", "p@npm:b", "git+https://example.invalid/a", "*", "*abc", "a**", "a.b",
                  "x(", "x)", "x(y", "'(x' --json", "a.b@1"]:
        yield Case("cache ls " + query, files=files, dirs=dirs)
    for sub in ["", "list", "add", "npx", "npx foo", "ls", "ls test", "ls missing@latest",
                "npx ls", "npx info", "npx info nope", "npx info --json", "ls -w unknown"]:
        yield Case("cache " + sub)
    for sub in ["ls", "ls a", "ls --json", "info abc", "info abcd", "info a", "info de", "info def",
                "info def2", "info f", "info ed", "info ed def2 --color=always", "info def def2 abc ff",
                "info def2 def abc --json", "info 12 2 def2 2", "info nondir", "info ac", "info ../x",
                "info unknown --json", "info abc abc", "info def no", "info def --silent"]:
        yield Case("cache npx " + sub, files=npx_files())
    for sub in ["npx ls", "npx info ab", "npx info ./", "npx info ''"]:
        yield Case("cache " + sub, dirs=("cache/_npx",))
    yield from linked_entry()
    for args in [[], ["add"], ["clean"], ["verify"]]:
        yield candidate(["npm", "cache", *args, ""])
