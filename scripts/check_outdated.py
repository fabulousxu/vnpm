"""test/lib/commands/outdated.js, including npm aliases and workspace dependencies."""

import json
from urllib.parse import unquote

from check_cli import Case
from check_ls import files
from check_view import packument
from mock_registry import Reply


def root(spec="^1", version="1.0.0", category="dependencies", key="p", name=None):
    packages = {"": {"name": "sample", category: {key: spec}}}
    if version is not None:
        packages["node_modules/" + key] = {"name": name or key, "version": version}
    return files(packages)


def route(url, method, path, headers, data):
    name = unquote(path.split("/")[-1])
    doc = packument(name)
    doc["homepage"] = "https://example.invalid/" + name
    doc["time"] = {"1.0.0": "2012-01-01T12:00:00Z", "1.2.0": "2019-01-01T09:00:00Z",
                   "2.0.0": "2098-01-01T12:00:00Z", "3.0.0-beta.1": "2099-01-01T00:00:00Z"}
    return Reply(doc)


def workspaces(cmd):
    pkgs = {"": {"name": "root", "workspaces": ["pkgs/*"], "dependencies": {"p": "1"}},
            "pkgs/a": {"name": "aa", "version": "1.0.0", "dependencies": {"p": "1.0.0"}},
            "pkgs/b": {"name": "@org/b", "version": "2.0.0", "dependencies": {"p": "*"}},
            "pkgs/c": {"name": "cc", "version": "3.0.0"},
            "node_modules/p": {"name": "p", "version": "1.0.0"}}
    return Case(cmd, files=files(pkgs), links={"project/node_modules/aa": "../pkgs/a",
                                               "project/node_modules/@org/b": "../../pkgs/b",
                                               "project/node_modules/cc": "../pkgs/c"})


def cases():
    for flags in ["", "--long", "-p", "-lp", "--json", "-l --json", "--color=always --long"]:
        for deps in [root(), root("1.0.0"), root(version=None), root("npm:p@^1", key="alias", name="p"),
                     root("npm:@org/p", key="alias", name="@org/p"), root("*", "2.0.0"), root(key="@org/p")]:
            yield Case(f"outdated {flags}", files=deps), route
    for kind in ["dependencies", "peerDependencies", "devDependencies", "optionalDependencies"]:
        for current in [None, "1.2.0"]:
            for flags in ["-l --json", "--omit=dev", "--omit=optional --omit=peer"]:
                yield Case(f"outdated {flags}", files=root(category=kind, version=current)), route
    for spec in ["^99", "not-there", "1.2.0", "next", "old", "npm:p", "npm:p@^2",
                 "git+https://example.invalid/a.git", "file:./thing", "invalid range", "https://example.invalid/t.tgz"]:
        yield Case("outdated -l --json", files=root(spec)), route
    for flags in ["p", "q", "p@1.0.0", "p p", "--json --long --parseable", "--all", "--package-lock-only",
                  "--offline", "--offline --json", "--no-workspaces", "-w absent", "--before=invalid",
                  "--before=2020-01-01", "--enjoy-by=2020-01-01", "--tag=old", "--before=2011-03-10",
                  "--before=2018-01-01 --min-release-age=1", "--min-release-age=1",
                  "--min-release-age=2 --min-release-age-exclude=p", "--min-release-age=0"]:
        yield Case(f"outdated {flags}", files=root()), route
    for pattern in ["p", "alias", "!p", "!q", "#p", "@(p)", "*", "q,p", "?", "[a-z]", "q", "p*", "p/**", "*/**", "**/p/**", "p/**/**",
                    "[!]", "[^]", "[[:lower:]]", "{a..s}", "p/../q", "q/../p"]:
        yield Case(["outdated", "--before=2016-01-01", "--min-release-age-exclude=" + pattern],
                   files=root("npm:p@^1", key="alias", name="p")), route
    for pattern in ["*", "**", "@org/*", "@org/p", "@other/*", "@org/p --min-release-age-exclude=x",
                    "@org/p/**", "@org/**", "**/p/**", "@org/**/p"]:
        yield Case(f"outdated --min-release-age=2 --min-release-age-exclude={pattern}", files=root(key="@org/p")), route
    for content, cmd in [("before=2015-01-01", "--min-release-age=1"),
                         ("min-release-age=2", "--before=2016-01-01"),
                         ("before=2015-01-01", "--min-release-age=0")]:
        yield Case("outdated " + cmd, files=root() | {"project/.npmrc": content + "\n"}), route
    for flags in ["", "-l", "-lp", "-l --json", "--no-workspaces", "-w aa", "-w @org/b",
                  "-w aa --include-workspace-root", "-w cc --json", "--workspaces", "--all", "p --json",
                  "-w aa --all --color=always", "-w aa --json", "--workspaces --long --color=always"]:
        yield workspaces("outdated " + flags), route
    nested = {"": {"name": "project", "dependencies": {"p": "1"}},
              "node_modules/p": {"name": "p", "version": "1.0.0", "dependencies": {"q": "1"}},
              "node_modules/q": {"name": "q", "version": "1.0.0"}}
    for flags in ["", "q", "q -l --json", "-a --long --json --maxsockets=1", "-a -lp --maxsockets=1"]:
        yield Case("outdated " + flags, files=files(nested)), route
    for flags in ["-g", "-g --json", "-g -lp", "-g p --long", "-g p --json"]:
        yield Case("outdated " + flags, files={"prefix/lib/node_modules/p/package.json":
                   json.dumps({"name": "p", "version": "1.0.0"})}), route
    for reply in [Reply({"name": "p", "versions": {}}), Reply({}), Reply(b"bad"),
                  Reply(packument()), Reply(packument() | {"homepage": None}),
                  Reply(packument(), headers={"npm-notice": "test", "cache-control": "no-store"}),
                  Reply(packument(), headers={"cache-control": "public, max-age=60"})] + [
                      Reply({"error": "unavailable"}, status) for status in [401, 403, 404, 429, 500]]:
        for flags in ["", "--json --long"]:
            yield Case("outdated " + flags, files=root()), reply
