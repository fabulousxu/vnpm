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


def simple_modules():
    # test/lib/commands/ls.js: simpleNmFixture. mockLs enables all by
    # default, so spell it out where the upstream case does not override it.
    return {
        "node_modules/foo": dict(name="foo", version="1.0.0", dependencies={"dog": "^1.0.0"}),
        "node_modules/dog": dict(name="dog", version="1.0.0"),
        "node_modules/chai": dict(name="chai", version="1.0.0"),
    }


def dependency_types():
    # diffDepTypesNmFixture includes two different copies of dog.
    tree = simple_modules()
    tree[""] = dict(name="test-npm-ls", version="1.0.0",
                    dependencies={"prod-dep": "^1.0.0", "chai": "^1.0.0"},
                    devDependencies={"dev-dep": "^1.0.0"}, optionalDependencies={"optional-dep": "^1.0.0"},
                    peerDependencies={"peer-dep": "^1.0.0"})
    tree["node_modules/dev-dep"] = dict(name="dev-dep", version="1.0.0", description="A DEV dep kind of dep",
                                        dependencies={"foo": "^1.0.0"})
    tree["node_modules/prod-dep"] = dict(name="prod-dep", version="1.0.0", description="A PROD dep kind of dep",
                                         dependencies={"dog": "^2.0.0"})
    tree["node_modules/prod-dep/node_modules/dog"] = dict(name="dog", version="2.0.0", description="A dep that bars")
    tree["node_modules/optional-dep"] = dict(name="optional-dep", version="1.0.0", description="Maybe a dep?")
    tree["node_modules/peer-dep"] = dict(name="peer-dep", version="1.0.0", description="Peer-dep description here")
    return tree


def dependency_filters():
    tree = dependency_types()
    # "--production" (#25, #76, #111) and "--long --depth=0" (#114).
    for cmd in ("ls --all", "ls --all --parseable", "ls --all --json"):
        yield Case(cmd + " --omit=dev --omit=peer", files=files(tree))
        # The "--dev" mocks (#22, #74, #109) can inject prod into
        # flatOptions.omit directly. The CLI validates and warns instead.
        yield Case(cmd + " --omit=peer --omit=prod --omit=optional", files=files(tree))
    yield Case("ls --json --long --depth=0", files=files(tree))
    tree[""]["dependencies"]["linked-dep"] = "^1.0.0"
    tree["linked-dep"] = dict(name="linked-dep", version="1.0.0")
    yield Case("ls --parseable --all --link", files=files(tree),
               links={"project/node_modules/linked-dep": "../linked-dep"})


def peer_problems():
    # invalid peer dep (#30), unmet peer dep (#33, #84, #117) and unmet
    # optional dep (#34, #85, #118). Check both streams and ELSPROBLEMS.
    tree = dependency_types()
    tree[""]["peerDependencies"] = {"peer-dep": "^2.0.0"}
    for cmd in ("ls --all", "ls --all --parseable", "ls --all --json"):
        yield Case(cmd, files=files(tree))
    missing = dict(name="test-npm-ls", version="1.0.0", peerDependencies={"peer-dep": "*"})
    yield Case("ls --all", files=files({"": missing}))
    tree = dependency_types()
    tree[""]["optionalDependencies"] = {"missing-optional-dep": "^1.0.0", "optional-dep": "^2.0.0"}
    for cmd in ("ls --all --color=always", "ls --all --parseable", "ls --all --json"):
        yield Case(cmd, files=files(tree))

    # "ignore missing optional deps" (#92–94). Only absent optional
    # edges are excused. A present but incompatible version is invalid.
    def requests(prefix):
        return {prefix + "-" + status: "1" for status in ("ok", "missing", "wrong")}

    root = dict(name="test-npm-ls-ignore-missing-optional", version="1.2.3",
                peerDependencies=requests("peer") | requests("peer-optional"),
                peerDependenciesMeta={name: {"optional": True} for name in requests("peer-optional")},
                optionalDependencies=requests("optional"), dependencies=requests("prod"))
    tree = {"": root}
    for kind in ("prod", "optional", "peer-optional", "peer"):
        for status, version in (("ok", "1.2.3"), ("wrong", "3.2.1")):
            name = kind + "-" + status
            tree["node_modules/" + name] = dict(name=name, version=version)
    for cmd in ("ls --all --json", "ls --all --parseable", "ls --all"):
        yield Case(cmd, files=files(tree))


def workspace_selection():
    # "workspace and missing optional dep" (#4).
    missing = {"": dict(name="root", dependencies={"foo": "^1.0.0"},
                        optionalDependencies={"bar": "^1.0.0"}, workspaces=["./baz"]),
               "baz": dict(name="baz", version="1.0.0"),
               "node_modules/foo": dict(name="foo", version="1.0.0")}
    yield Case("ls --all --include-workspace-root -w baz", files=files(missing),
               links={"project/node_modules/baz": "../baz"})

    # "loading a tree containing workspaces" (#48–56). A dependency
    # under d is reachable both directly and through workspace a.
    tree = {"": dict(name="workspaces-tree", version="1.0.0", workspaces=["./a", "./b", "./d", "./group/*"],
                     dependencies={"pacote": "1.0.0"})}
    links = {}
    for loc in ("a", "b", "d", "group/e", "group/f"):
        name = loc.split("/")[-1]
        tree[loc] = dict(name=name, version="1.0.0")
        links["project/node_modules/" + name] = "../" + loc
    tree["a"].update(dependencies={"c": "^1.0.0", "d": "^1.0.0"}, devDependencies={"baz": "^1.0.0"})
    tree["d"]["dependencies"] = {"foo": "^1.1.1"}
    tree["node_modules/foo"] = dict(name="foo", version="1.1.1", dependencies={"bar": "^1.0.0"})
    for name in ("c", "bar", "baz", "pacote"):
        tree["node_modules/" + name] = dict(name=name, version="1.0.0")
    for options in ("--depth=0 --color=always", "--depth=0 --color=always --no-workspaces", "",
                    "--omit=dev --omit=peer --omit=optional", "d", "-w a", "-w d --include-workspace-root",
                    "-w ./group", "-w d bar"):
        yield Case(("ls --all " + options).rstrip(), files=files(tree), links=links)


def format_filters():
    # Missing package.json (#3, #63, #97) differs from a manifest with
    # only extraneous children (#5, #64, #78, #98).
    tree = simple_modules()
    for cmd in ("ls --all", "ls --all --parseable", "ls --all --json"):
        yield Case(cmd, files=files(tree))
    root = dict(name="test-npm-ls", version="1.0.0", dependencies={"foo": "^1.0.0"})
    tree[""] = root
    for cmd in ("ls --all", "ls --all --parseable", "ls --all --parseable --long", "ls --all --json"):
        yield Case(cmd, files=files(tree))
    # Dot as a root selector (#13), then direct and nested matches,
    # and the unadorned --parseable paths at three depths (#62, #66–72).
    root["dependencies"]["ipsum"] = "^1.0.0"
    yield Case("ls --depth=0 .", files=files(tree))
    root["dependencies"] = {"foo": "^1.0.0", "chai": "^1.0.0"}
    for args in ("--all", "--all chai", "--all dog", "", "--depth=0", "--depth=1"):
        yield Case(("ls --parseable " + args).rstrip(), files=files(tree))
    # Multiple version filters (#15, #68, #103).
    root["dependencies"]["ipsum"] = "^1.0.0"
    tree["node_modules/ipsum"] = dict(name="ipsum", version="1.0.0")
    for cmd in ("ls --all", "ls --all --parseable", "ls --all --json"):
        yield Case(cmd + " dog@* chai@1.0.0", files=files(tree))
    # The overridden-dep test under ls --parseable (#65) also sets long.
    override = {"": dict(name="test-overridden", version="1.0.0",
                         dependencies={"foo": "^1.0.0"}, overrides={"bar": "1.0.0"}),
                "node_modules/foo": dict(name="foo", version="1.0.0", dependencies={"bar": "^2.0.0"}),
                "node_modules/bar": dict(name="bar", version="1.0.0")}
    for cmd in ("ls --all --parseable --long", "ls --all --parseable"):
        yield Case(cmd, files=files(override))
    # Global roots (#45, #90, #124) discover a nested directory even
    # when the corresponding manifest omits its dependency declaration.
    global_tree = {f"prefix/lib/node_modules/{loc}/package.json":
                   json.dumps(dict(name=loc.split("/")[-1], version="1.0.0"))
                   for loc in ("a", "b", "b/node_modules/c")}
    for cmd in ("ls -g --all", "ls -g --all --parseable", "ls -g --all --json"):
        yield Case(cmd, files=global_tree)


def repeated_edges():
    # Invalid deduped dep (#31), deduped missing dep (#32) and multiple
    # invalid reasons on a cycle (#125).
    def package(name, version="1.0.0", **deps):
        result = dict(name=name, version=version)
        if deps:
            result["dependencies"] = deps
        return result

    yield Case("ls --all --color=always", files=files({
        "": package("invalid-deduped-dep", a="^1.0.0", b="^2.0.0"),
        "node_modules/a": package("a", b="^2.0.0"), "node_modules/b": package("b")}))
    yield Case("ls --all", files=files({
        "": package("test-npm-ls", a="^1.0.0", b="^1.0.0"),
        "node_modules/a": package("a", b="^1.0.0")}))
    yield Case("ls --all", files=files({
        "": package("test-npm-ls", cat="^2.0.0", dog="^1.2.3"),
        "node_modules/cat": package("cat", dog="^2.0.0"),
        "node_modules/dog": package("dog", cat=""), "node_modules/chai": package("chai", dog="2.x")}))
    # Cycle with a matching argument (#36) or path output (#86).
    cycle = {"": package("test-npm-ls", a="^1.0.0"), "node_modules/a": package("a", b="^1.0.0"),
             "node_modules/b": package("b", a="^1.0.0")}
    yield Case("ls --all a --color=always", files=files(cycle))
    yield Case("ls --all --parseable", files=files(cycle))
    # Scoped deduplication in different discovery orders (#39, #40).
    names = ("@npmcli/a", "@npmcli/b", "@npmcli/c")
    for match, cmd in (("@npmcli/b", "ls --all --color=always"), ("@npmcli/c", "ls --all")):
        tree = {"": package("dedupe-entries", **dict.fromkeys(names, "^1.0.0"))}
        for name in names:
            deps = {} if name == match else {match: "^1.0.0"}
            tree["node_modules/" + name] = package(name, "1.1.2" if name == "@npmcli/b" else "1.0.0", **deps)
        yield Case(f"{cmd} {match}", files=files(tree))
    # Filtering by child of missing dep (#46) and depth-limited lookup
    # where a also occurs at the end of the b → c → d → a path (#58).
    yield Case("ls --all c", files=files({
        "": package("filter-by-child-of-missing-dep", a="^1.0.0"),
        "node_modules/b": package("b", c="^1.0.0"), "node_modules/c": package("c"),
        "node_modules/d": package("d", c="^2.0.0"), "node_modules/d/node_modules/c": package("c", "2.0.0")}))
    yield Case("ls --all --depth=0 a", files=files({
        "": package("test-pkg-arg-filter-with-depth-opt", a="^1.0.0", b="^1.0.0"),
        "node_modules/a": package("a"), "node_modules/b": package("b", c="^1.0.0"),
        "node_modules/c": package("c", d="^1.0.0"), "node_modules/d": package("d", a="^1.0.0")}))
    yield Case("ls --all", files=files({
        "": package("print-deduped-symlinks", a="^1.0.0", b="^1.0.0"),
        "b": package("b"), "node_modules/a": package("a", b="^1.0.0")}),
        links={"project/node_modules/b": "../b"})


def linked_development():
    # The devDependencies of linked store and file packages are not
    # installed as root dependencies (#145, #146).
    for root, name, spec, target in (
        ("test-linked-store", "nopt", "^1.0.0", ".store/nopt@1.0.0/node_modules/nopt"),
        ("test-linked-transitive", "pkg-a", "file:./pkg-a", "../pkg-a"),
    ):
        location = "node_modules/" + target if target.startswith(".store") else name
        tree = {"": dict(name=root, version="1.0.0", dependencies={name: spec}),
                location: dict(name=name, version="1.0.0", devDependencies={"tap": "^16.0.0"})}
        yield Case("ls --all --install-strategy=linked", files=files(tree),
                   links={"project/node_modules/" + name: target})


def extra_listings():
    yield from dependency_filters()
    yield from peer_problems()
    yield from workspace_selection()
    yield from format_filters()
    yield from repeated_edges()
    yield from linked_development()


def listing_cases():
    return [*basics(), *more(), *extra_listings()]
