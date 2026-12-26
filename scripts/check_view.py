"""npm test/lib/commands/view.js against real HTTP fixtures and isolated directories."""

import json
from urllib.parse import unquote

from check_cli import Case
from mock_registry import Reply


def packument(name="p", versions=("2.0.0", "1.2.0", "3.0.0-beta.1", "1.0.0"), latest="2.0.0"):
    def manifest(v):
        return {"_id": name + "@" + v, "name": name, "version": v, "license": "MIT",
                "description": "Pkg " + v, "nullable": None, "private": False, "zero": 0, "empty": "",
                "dist": {"tarball": "https://registry.invalid/a.tgz", "shasum": "a"*40, "unpackedSize": 1150},
                "dependencies": {"a.b": "3", "aa": "^4"}, "readme": "manifest README",
                "author": {"name": "Jo", "email": "j@example.invalid", "url": "http://example.invalid"},
                "_npmUser": {"name": "publisher", "trustedPublisher": {"id": "ci"}}}

    return {"_id": name, "name": name, "readme": "root README", "description": "pkg",
            "keywords": ["one", "二"], "single": [1], "emptyList": [], "docs": [{"src": "a"}],
            "maintainers": [{"name": "A", "email": "a@example.invalid"}, {"name": "B", "url": "b"}],
            "dist-tags": {"next": "3.0.0-beta.1", "latest": latest, "old": "1.2.0"},
            "versions": {v: manifest(v) for v in versions}}


def workspace():
    files = {"project/package.json": json.dumps({"name": "root", "workspaces": ["pkgs/*"]})}
    for key, name in zip(["a", "b", "c"], ["aa", "@scope/b", "cc"]):
        files[f"project/pkgs/{key}/package.json"] = json.dumps({"name": name})
    return files


def route(url, method, path, headers, data):
    name = unquote(path.split("/")[-1])
    return Reply(packument(name))


def mixed(url, method, path, headers, data):
    if path != "/aa":
        return Reply({"error": "missing"}, 404)
    return route(url, method, path, headers, data)


def projection_cases():
    # test/lib/commands/view.js, "package field access with --json preserves value shapes".
    doc = packument(versions=("1.0.0", "1.0.1"), latest="1.0.1")
    doc["dist-tags"] = {"latest": "1.0.1", "next": "1.0.0"}
    first, second = doc["versions"].values()
    first["_npmUser"]["email"] = "publisher@example.invalid"
    first["metadata"] = {"release": {"stable": True}, "empty": [], "channels": ["latest", "next"]}
    first["items"] = [{"tags": ["one", "two"]}]
    second["metadata"] = {"channels": ["next"]}
    doc["maintainers"] = [{"name": name, "url": f"https://{name}.invalid"} for name in ["a", "b"]]
    for query in ["metadata.release.stable", "metadata.release", "metadata.empty", "metadata.channels",
                  "metadata[channels]", "metadata.channels[0]", "maintainers.url", "items.tags",
                  "metadata.channels metadata.release", "metadata.channels missing"]:
        yield Case(f"view p@1.0.0 {query} --json"), Reply(doc)
    yield Case("view p@1.0.1 metadata.channels --json"), Reply(doc)
    for query in ["--json", "versions --json", "metadata.channels --json", "items --json",
                  "author", "maintainers.name"]:
        yield Case(f"view p@^1 {query}"), Reply(doc)
    for flags in ["", " --json"]:
        yield Case("view p versions" + flags), Reply(packument(versions=("2.0.0",)))


def workspace_error_cases():
    # test/lib/commands/view.js, 404 workspaces. A successful workspace
    # named "error" shares its JSON key with the final error report.
    files = workspace()
    files["project/pkgs/b/package.json"] = json.dumps({"name": "error"})

    def responses(statuses):
        def serve(url, method, path, headers, data):
            if path in statuses:
                return Reply({"error": "unavailable"}, statuses[path])
            return route(url, method, path, headers, data)
        return serve

    for flags in ["--loglevel=warn", ". version", ". version --color=always", ". version --silent",
                  ". version --loglevel=error", ". emptyList", ". miss", ".@1 version"]:
        yield Case(f"view --ws --json {flags}", files=files), responses({"/cc": 404})
    for callback in [route, mixed]:
        yield Case("view . version --ws --json", files=files), callback

    # A non-404 stops iteration. Preserve the output buffered before that
    # workspace, including earlier 404s, and do not request later members.
    for flags in ["--loglevel=error", ". version --loglevel=error", ". version --json"]:
        yield Case(f"view --ws {flags}", files=files), responses({"/error": 500})
    for statuses in [{"/cc": 500}, {"/aa": 404, "/cc": 500}, {"/error": 404, "/cc": 403}]:
        yield Case("view . version --ws --json", files=files), responses(statuses)


def empty_field_cases():
    # test/lib/utils/queryable.js: Queryable.ALL is an explicit empty argument.
    # Passing a list prevents shlex from dropping it as inter-argument whitespace.
    for fields in [[""], ["", "name"], ["name", ""], ["", ""], ["", "notFound"]]:
        for flags in [[], ["--json"]]:
            yield Case(["view", "p", *fields, *flags]), route


def redaction_cases():
    # test/lib/utils/display.js "json output redacts by default".
    uid = "550e8400-e29b-41d4-a716-446655440000"
    doc = packument()
    doc["versions"]["2.0.0"].update({
        "id": uid, "metadata": {"url": "https://registry.npmjs.org/", "id": uid},
        "items": [None, False, 0, uid], "labels": {uid: "first", "***": "last"},
    })
    for fields in ["id", "metadata", "metadata id", "items", "labels"]:
        for flags in ["", " --json"]:
            yield Case("view p " + fields + flags), Reply(doc)
    for flags in ["", " --json"]:
        yield Case("view . id metadata --workspaces" + flags, files=workspace()), Reply(doc)


def cases():
    yield from empty_field_cases()
    for fields in ["", "version", "name version", "name notFound", "description", "dist", "dist.shasum",
                   "versions", "versions[0]", "dist-tags", "dist-tags.latest", "readme", "readme version",
                   "dependencies[a.b]", "author", "author.email", "maintainers", "maintainers.email",
                   "maintainers.url", "maintainers[1].url", "maintainers[1].name", "keywords", "single",
                   "emptyList", "docs", "docs.src", "nullable", "zero", "empty", "private", "does.not.exist",
                   "name name", "_npmUser", "_contentLength", "versions[]", "nullable.x", "emptyList.x",
                   "maintainers.name maintainers.url", "empty private nullable zero", "dist-tags.next versions"]:
        for flags in ["", " --json"]:
            yield Case("view p " + fields + flags), route
    for spec in ["p@*", "p@^1", "p@next", "p@old", "p@1.2", "p@latest", "p@=2.0.0", "p@notthere",
                 "p@9", "p@3.0.0-beta.1", "p@>=1", "p@npm:q", "@scope/p@1", "p@1.0.0 -w nope"]:
        for fields in ["version", "name version --json", "keywords --json", "--json"]:
            yield Case(f"view {spec} {fields}"), route
    for cmd in ["info @scope/z author", "show p version", "v p versions", "view p --color=always",
                "view p@1 name version --color=always", "view p --tag=next", "view @scope/p --silent",
                "view p --registry={URL}api/ --json", "view --json", "view .@1 version", "view . name"]:
        yield Case(cmd, files={"project/package.json": '{"name":"p"}'}), route
    for cmd in ["view @scope/pkg name", "view @scope/pkg --json", "view p --json --scope=scope"]:
        yield Case(cmd, files={"project/.npmrc": "@scope:registry={URL}private/\n"}), route
    rich = packument()
    rich["time"] = {"2.0.0": "2019-08-02T03:04:05Z", "1.2.0": "2010-01-01T00:00:00Z",
                    "1.0.0": "2011-01-02T00:00:00Z"}
    rich["dist-tags"].update({k: "1.0.0" for k in ["v1", "v2", "v3", "beta", "alpha"]})
    release = rich["versions"]["2.0.0"]
    release.update({"deprecated": "try another", "homepage": {"url": "https://example.invalid/"},
                    "bin": {"a": "a.js", "b": "b.js"}, "license": {"type": "Apache-2.0"},
                    "dependencies": {f"d{i}": f"~{i}" for i in range(29)}})
    release["dist"]["integrity"] = "sha512-" + "a"*88
    for cmd in ["view p", "view p --unicode", "view p --color=always", "view p --json", "view p@>=1"]:
        yield Case(cmd), Reply(rich)
    for doc in [{"_id": "p", "time": {"unpublished": {"time": "yesterday"}}},
                {"_id": "p", "name": "p"}, {"name": "p", "versions": {}, "dist-tags": {"latest": "1.0.0"}},
                packument(versions=("1.0.0", "2.0.0", "bogus", "020.0.0")), packument(versions=("2.0.0",)),
                {"dist-tags": {"latest": "1.0.0"}, "versions": {"1.0.0": {"version": "1.0.0"}}},
                b"not json", b'{"a":', b"null"]:
        for flags in ["", "--json"]:
            yield Case("view p " + flags), Reply(doc)
    for status in [401, 403, 404, 429, 500]:
        for flags in ["", "--json", "--color=always"]:
            yield Case("view @scope/p@1 " + flags), Reply({"error": "not available"}, status)
    for flags in ["", "--json"]:
        yield Case("view p version " + flags), Reply(packument(), headers={"npm-notice": "registry message"})
        yield Case("view p version " + flags), Reply(packument(), headers={
            "npm-notice": "registry message", "cache-control": "no-store"})
        yield Case("view p " + flags), Reply(packument(), headers={"cache-control": "max-age=3600"})
    for flags in [". name --ws", ". version --ws --json", ". --ws --json", ".@1 version --ws --json",
                  ". name version --ws --include-workspace-root", ". --ws", "p version -w aa", ". version -w aa",
                  ".@1 name --ws", ". version -w nope", ". miss --ws --json", ". name --json -w @scope/b",
                  "-w @scope/b", "-w @scope/b --json", ". miss --ws", ". versions --ws --json"]:
        for callback in [route, mixed]:
            yield Case("view " + flags, files=workspace()), callback
    yield from projection_cases()
    yield from workspace_error_cases()
    yield from redaction_cases()


def local_cases():
    for value in ('null', '0', 'false', 'true', '123', '"hi"', '""', '[]', '{}'):
        for flags in ('', ' --json'):
            yield Case('view ./other' + flags, files={'project/other/package.json': value})
    for cmd in ["view", "view . --json", "view .@1 name", "view --global", "view p --json",
                "view p@1.0.0", "view @scope/p", "view 'pkg@bad tag'", "view @bad", "view . --ws",
                "view file:../missing --allow-directory=none", "view ../missing --json", "view --json --silent"]:
        yield Case(cmd)
    for pkg in ["{", "{}", '{"name":"a"}', '{"name":"@scope/p"}', '{"name":"a","version":"1.2.3"}']:
        for cmd in ["view", "view .@1 version --json", "view file:../a --json", "view ../a", "view ../a name",
                    "view ./ --allow-directory=none --json", "view ./ version --json"]:
            yield Case(cmd, files={"project/package.json": pkg, "a/package.json": pkg})



def check_display(npm, env, binary):
    from check_data import check_values

    sizes = [str(n) for n in range(1000)]
    for unit in [1000, 1000000, 1000000000]:
        sizes.extend(str(n * unit // 20 + shift)
                     for n in range(21, 350, 2) for shift in [-1, 0, 1])
    sizes.extend(str(edge + i) for edge in [1000, 999950, 999950000, 2**53 - 4] for i in range(-3, 4))
    check_values(npm, env, binary, "displayBytes", sizes, """
      const fmt = require('./lib/utils/format-bytes.js')
      console.log(JSON.stringify(inputs.map(s => [fmt(+s),fmt(+s,false)])))
    """)
    offsets = [str(sign*(sec*1000+shift)) for sign in [1,-1] for shift in [-501,-500,0,500,501]
               for sec in [0,1,30,60,120,3600,7200,86400,172800,604800,1209600,2592000,5184000,
                           31536000,63072000,999999999]]
    check_values(npm, dict(env, TZ="UTC"), binary, "displayRelative", offsets, """
      const relative = require('tiny-relative-date')
      console.log(JSON.stringify(inputs.map(s => relative(new Date(1700000000000 + (+s)), new Date(1700000000000)))))
    """)
