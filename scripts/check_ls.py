"""End-to-end listings modeled on test/lib/commands/ls.js and ll.js."""

import json

from check_cli import Case


def files(packages):
    return {"project/" + (loc + "/" if loc else "") + "package.json": json.dumps(pkg)
            for loc, pkg in packages.items()}


def installed():
    return {
        "": {"name": "sample", "version": "1.0.0", "description": "Root\nsecond line",
             "dependencies": {"a": "^1", "b": "^2", "alias": "npm:bee@1"},
             "devDependencies": {"@org/c": "1"}, "optionalDependencies": {"d": "*"},
             "peerDependencies": {"p": "1"}},
        "node_modules/a": {"name": "a", "version": "1.0.1", "description": "First",
                           "dependencies": {"b": "2", "sub": "*", "deep": "1"}},
        "node_modules/a/node_modules/deep": {"name": "deep", "version": "1.2.0",
                                            "dependencies": {"b": "^2", "a": "1"}},
        "node_modules/a/node_modules/sub": {"name": "sub", "version": "3.2.1"},
        "node_modules/b": {"name": "b", "version": "2.0.0", "dependencies": {"a": "*"}},
        "node_modules/alias": {"name": "bee", "version": "1.0.0"},
        "node_modules/@org/c": {"name": "@org/c", "version": "1.0.0", "dependencies": {"a": "*"}},
        "node_modules/d": {"name": "d", "version": "2.1.0"},
        "node_modules/p": {"name": "p", "version": "1.1.0"},
    }


def basics():
    for pkg in [None, "{}", "{", '{"version":"1.0.0"}', '{"name":"x","version":"1.0.0"}']:
        for cmd in ["ls", "ll", "ls --json", "ls --parseable", "ls missing", "ls missing --json",
                    "ls missing -p", "ls -lp", "ll --json"]:
            yield Case(cmd, files={} if pkg is None else {"project/package.json": pkg})
    clean = installed()
    for flags in ["", "--all", "--unicode", "-a --unicode", "--no-unicode --depth=1",
                  "--depth=0", "--depth=-1", "--depth=2", "--omit=dev", "--omit=optional",
                  "--omit=peer", "--omit=optional --include=optional", "--link", "deep", "sub a",
                  "@org/c", "a@2", "b@^2.0.0", "d", "notfound", "alias", "bee", "1", "*",
                  "deep --depth=0", "a --depth=1", "--legacy-peer-deps", "--install-strategy=linked"]:
        for mode in ["", "--json", "--parseable --long"]:
            yield Case(f"ls {mode} {flags}", files=files(clean))
    for cmd in ["ll", "ll --all --json", "ll --unicode -a", "ls --long --depth=1", "ls --color=always",
                "ls --color=always a", "ls --color=always --json", "list --all", "la", "ls --all --json -p"]:
        yield Case(cmd, files=files(clean))
    bad = {"": {"name": "sample", "version": "1.0.0", "dependencies": {"a": "^1", "b": "^2",
               "missing": "*"}, "optionalDependencies": {"optional": "*"}},
           "node_modules/a": {"name": "a", "version": "1.0.1", "dependencies": {"b": "^3", "q": "^1"}},
           "node_modules/b": {"name": "b", "version": "1.1.0"}, "node_modules/c": {"version": "1.0.0"}}
    for cmd in ["ls", "ll", "ls --json", "ls --all", "ls --all --json", "ls --long --json",
                "ls -lp --all", "ls -p", "ls missing", "ls --link", "ls a", "ls --json b",
                "ls --json --silent", "ls --omit=optional", "ls --silent", "ls --color=always",
                "ls --unicode --all", "ls --parseable missing", "ls 'bad name'"]:
        yield Case(cmd, files=files(bad))
    for cmd in ["ls --package-lock-only", "ls --package-lock-only --json", "ll --package-lock-only",
                "ls --global", "ls --global --json"]:
        yield Case(cmd)


def more():
    pkg = {"name": "root", "version": "1.2.3", "workspaces": ["lib/*"], "dependencies": {"a": "*"}}
    entries = {"": pkg, "node_modules/a": {"name": "a", "version": "2.0.0"},
               "lib/b": {"name": "b", "version": "1.0.0", "dependencies": {"a": "2", "d": "*"}},
               "lib/c": {"name": "@org/c", "version": "2.1.0", "devDependencies": {"b": "1"}},
               "lib/b/node_modules/d": {"name": "d", "version": "0.1.0"}}
    ws_links = {"project/node_modules/b": "../lib/b", "project/node_modules/@org/c": "../../lib/c"}
    for flags in ["", "--workspaces", "-w b", "-w @org/c", "--no-workspaces",
                  "--include-workspace-root -w b", "--link", "d", "--omit=dev", "--all",
                  "--depth=0", "--unicode", "--workspace=missing", "--color=always", "--color=always b"]:
        for mode in ["", "-l --json", "-lp"]:
            yield Case(f"ls {flags} {mode}", files=files(entries), links=ws_links)
    for cmd in ["ls -w b", "ls -w missing", "ls --all --json", "ll --all --json", "ls --no-workspaces"]:
        yield Case(cmd, files=files(entries))
    for cmd in ["ls", "ll", "ls -p", "ls -l --json"]:
        yield Case(cmd, files=files(entries), links=ws_links, cwd="project/lib/b")
    lock = {"lockfileVersion": 3, "packages": {
        "": {"name": "demo", "version": "1.1.0", "dependencies": {"a": "^1", "c": "*"}},
        "node_modules/a": {"version": "1.2.3", "dependencies": {"b": "^3"},
                           "resolved": "https://registry.local/a.tgz", "integrity": "sha512-test",
                           "patched": {"path": "patches/a.diff", "integrity": "sha512-patch"}},
        "node_modules/b": {"version": "3.2.1", "resolved": "github:owner/project#main",
                           "packageExtensionsApplied": {"selector": "b@3", "dependencies": ["z"]}},
        "node_modules/c": {"version": "2.2.0", "dependencies": {"b": "^3"}},
    }}
    for flag in ["", "--all", "--long", "--all --json", "--all --long --json", "--parseable", "b",
                 "--link", "--depth=2 --unicode", "b@^3 --json", "--all --color=always"]:
        yield Case(f"ls --package-lock-only {flag}", files={"project/package-lock.json": json.dumps(lock)})
    for cmd in ["ls", "ls --json", "ls --all", "ll --all", "ls --all --json", "ls --parseable --long",
                "ls --json --long", "ls --all --color=always", "ls --all --depth=0"]:
        fixture = files({"": {"name": "app", "dependencies": {"a": "*"}, "overrides": {"b": "3.1.0"}},
                         "node_modules/a": {"name": "a", "version": "1.2.3", "dependencies": {"b": "1"}},
                         "node_modules/b": {"name": "b", "version": "3.1.0"}})
        yield Case(cmd, files=fixture)
    for cmd in ["ls -g", "ll -g --json", "ls -g --parseable --long", "ls -g --json", "ls -g --all"]:
        yield Case(cmd, files={"prefix/lib/node_modules/a/package.json": '{"name":"a","version":"1.0.0"}'})
    for cmd in ["ls -a", "ls -a --json", "ls -alp", "ls --color=always -a", "ls --link --json"]:
        yield Case(cmd, files=files({"": {"name": "app", "dependencies": {"linked": "file:../linked"}}}) |
                   {"linked/package.json": '{"name":"linked","version":"1.0.0","dependencies":{"x":"1"}}',
                    "linked/node_modules/x/package.json": '{"name":"x","version":"1.0.0"}'},
                   links={"project/node_modules/linked": "../../linked"})


def listing_cases():
    return [*basics(), *more()]
