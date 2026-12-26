"""pkg.js and workspace integration. Only temporary projects are ever modified."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot
from check_data import json_equal
from reference import reference_command
from test_ports import guard


def sample():
    return {"name": "demo", "version": "1.0.0", "description": "it's a package",
            "private": False, "main": "index.js", "keywords": ["one", "two"],
            "dependencies": {"foo": "^1.0.0", "@scope/abc": "*"}, "count": 5,
            "scripts": {"test": "echo ok", "test.one": "echo one"}, "empty": None,
            "contributors": [{"name": "first", "email": "a@example.test"}, {"name": "second"}]}


def project(pkg):
    return {"project/package.json": json.dumps(pkg, ensure_ascii=False)}


def workspaces():
    return {
        "project/package.json": '{"name":"root","version":"1.0.1","workspaces":["pkgs/*","other/*"]}',
        "project/pkgs/a/package.json": '{"name":"aa","version":"0.5.3","flags":[1,2]}',
        "project/pkgs/b/package.json": '{"name":"@scope/b","test":true,"meta":{"v":2}}',
        "project/other/x/package.json": '{"name":"xx"}',
    }


def workspace_manifests():
    return {
        "project/package.json": {"name": "root", "version": "1.0.0", "workspaces": ["packages/*"]},
        "project/packages/a/package.json": {"name": "a", "version": "1.0.0"},
        "project/packages/b/package.json": {"name": "b", "version": "1.2.3"},
    }


def display_cases():
    # test/lib/utils/display.js "json output redacts by default". The manifest
    # and the nested values retain their original bytes and JSON types.
    uid = "550e8400-e29b-41d4-a716-446655440000"
    obj = {"url": "https://registry.npmjs.org/", "id": uid}
    values = {"id": uid, "metadata": obj, "items": [None, False, 0, uid],
              "labels": {uid: "first", "***": "last"}}
    files = project({"name": "p", **values})
    for fields in ["id", "metadata", "metadata id", "items", "labels"]:
        for flags in ["", " --json"]:
            yield Case("pkg get " + fields + flags, files=files)
    tree = workspaces() | {"project/pkgs/a/package.json": json.dumps({"name": "aa", **values})}
    for flags in ["", " --json"]:
        yield Case("pkg get id metadata --workspaces" + flags, files=tree)


def get_cases():
    # test/lib/commands/pkg.js "get", "workspaces", "single workspace".
    files = project(sample())
    cases = [Case(args, files=files) for args in ["pkg", "pkg blah", "pkg get -g", "pkg get --json -g",
             "pkg get --workspaces", "pkg get name --workspace missing", "pkg get --include-workspace-root"]]
    for fields in ["", "name", "missing", "name missing", "name name", "name version private",
                   "private", "empty", "count", "dependencies", "dependencies.foo",
                   "dependencies[@scope/abc]", "scripts[test.one]", "keywords", "keywords[0]",
                   "keywords.1", "contributors", "contributors.name", "contributors.email",
                   "contributors[0].name", "contributors[].name", "keywords[]", "name.length",
                   "name[0]", "nothing.foo", "description", "count empty name keywords private"]:
        for opt in ["", " --json"]:
            cases.append(Case("pkg get " + fields + opt, files=files))
    for fields in ["", "count", "private", "empty", "dependencies", "name version", "contributors.email"]:
        cases.append(Case("pkg get " + fields + " --color=always", files=files))
    for args in ["pkg get", "pkg get --json", "pkg get name"]:
        cases.extend([Case(args), Case(args, files=project({})), Case(args, files=project(None)),
                      Case(args, files=project(["x", "y"])), Case(args, dirs=("project/package.json",))])
    for text in ["{", "", "not json", '{"name":"bad",}', '{"a":]', '{\n  nope}',
                 '\ufeff{"name":"ok"}', '{"name":"a","name":"b"}']:
        for flag in ["", " --json"]:
            cases.append(Case("pkg get name" + flag, files={"project/package.json": text}))
    tree = workspaces()
    for args in ["name --workspaces", "--workspaces", "name version --workspaces", "flags --workspaces",
                 "meta --workspaces", "missing --workspaces", "name --include-workspace-root --workspaces",
                 "name -w aa -w xx -w aa", "name -w pkgs", "name -w ./pkgs/", "name -w pkgs/a",
                 "name -w @scope/b", "name -w missing", "name -w missing --include-workspace-root",
                 "name -w missing -w otherone", "name -w pkgs/*", "name --no-workspaces -w aa",
                 "name -g -w aa"]:
        for flag in ["", " --json"]:
            cases.append(Case("pkg get " + args + flag, files=tree))
    for args in ["name", "name --json", "name -w ../b", "name --workspaces", "name --no-workspaces",
                 "name --include-workspace-root", "name --workspace=xx", "name -w ./"]:
        cases.append(Case("pkg get " + args, "project/pkgs/a", files=tree))
    for extra in [{"project/pkgs/b/package.json": '{"name":"aa"}'},
                  {"project/pkgs/b/package.json": "{"}, *[project({"workspaces": w}) for w in [True, [1]]]]:
        cases.append(Case("pkg get name --workspaces", files=tree | extra))
    # The empty string must survive a multi-key query, unlike a missing field.
    root = {"name": "foo", "version": "1.1.1"}
    cases += [
        Case("pkg -g"),
        Case("pkg get name author", files=project({"name": "foo", "author": ""})),
        Case("pkg get name version dependencies", files=project({"name": "foo"})),
        Case("pkg get scripts.test", files=project({**root, "scripts": {"test": "node test.js"}})),
    ]
    for key in ["version", "files", "files[0]"]:
        cases.append(Case("pkg get " + key, files=project({**root, "files": ["index.js", "cli.js"]})))
    members = {path: json.dumps(pkg) for path, pkg in workspace_manifests().items()}
    for args in ["name version --workspaces", "name version --workspaces --json",
                 "name version -w packages/a", "version -w packages/a"]:
        cases.append(Case("pkg get " + args, files=members))
    cases.extend(display_cases())
    return cases


def sparse_cases():
    # test/lib/utils/queryable.js "set arrays" and pkg.js "set".
    # A later spread enumerates present properties, unlike JSON.stringify.
    files = project({"name": "demo"})
    for args in [
        "foo[1]=b foo.key=x --force",
        "foo[1]=b foo[0]=a foo.key=x --force",
        "foo[1]=b foo[4]=e foo[]=f foo.key=x --force",
        "foo[1]=b foo[0].a=a foo.key=x --force",
        "foo[0].bar[1].nested[2]=x foo[0].bar.key=y --force",
        "foo[2]=1 foo[0]=null foo.key=4 --force --json",
        "foo[0]=null foo[2]=1 foo[1]=null foo.key=4 --force --json",
        "foo[1]=b foo.key=x",  # rejected, no intermediate write
        "scripts[2]=build",
        "scripts[2]=build scripts[0]=test",
        "scripts[2]=true --json",
        "scripts[0]=null scripts[1]=true --json",
        "workspaces[2]=pkg/*",
        "workspaces[1]=null --json",
        "workspaces[1]=1 --json",
        "dependencies[2]=x optionalDependencies[3]=y",
        "devDependencies[4]=x peerDependencies[1]=y",
    ]:
        yield Case("pkg set " + args, files=files)
    explicit = project({"name": "demo", "foo": [None, "b"]})
    yield Case("pkg set foo.key=x --force", files=explicit)
    yield Case("pkg delete foo[0] foo[0]", files=explicit)


def edit_cases():
    # pkg.js "set" and "delete": mixed keys, array pushes, equals inside a value,
    # JSON parsing, nested deletes. Compare every byte, mode and symlink.
    files = project(sample())
    cases = [Case(args, files=files) for args in [
        "pkg set", "pkg delete", "pkg set --json", "pkg delete --json", "pkg set name=bar",
        "pkg set name=abc version=4.5.6", "pkg set name=", "pkg set =abc", "pkg set invalid",
        "pkg set description=a=b=c", "pkg set name=changed bad", "pkg set name=changed scripts.x.y=z",
        "pkg set name.x=bad", "pkg set name.x=allowed --force", "pkg set authors[].name=user",
        "pkg set contributors[].name=third", "pkg set keywords[]=abc", "pkg set keywords[4]=end",
        "pkg set keywords.prop=x", "pkg set keywords.prop=x -f", "pkg set scripts[]=x",
        "pkg set keywords=[] --json", "pkg set private=true count=11 empty=null --json",
        "pkg set version=invalid --json", "pkg set scripts.foo=5 --json", "pkg set scripts=bad",
        "pkg set workspaces=bad", "pkg set workspaces=[] --json", "pkg set workspaces[]=packages/*",
        "pkg set scripts[test.one]=new", "pkg set dependencies.new=1.2.3",
        "pkg delete name", "pkg delete name version", "pkg delete scripts.test",
        "pkg delete contributors[0]", "pkg delete contributors[1].email", "pkg delete keywords[8]",
        "pkg delete missing.path", "pkg delete keywords[]", "pkg delete missing", "pkg delete name.x",
        "pkg delete scripts[test.one]", "pkg delete dependencies.foo dependencies[@scope/abc]",
        "pkg set name=foo --dry-run", "pkg set -g ok=x", "pkg delete --global name",
    ]]
    cases.extend([
        Case(["pkg", "delete", ""], files=files),
        Case(["pkg", "set", "name=ok", "bad[]"], files=files),
        Case(["pkg", "set", "custom=" + json.dumps({"a": [1, 2]}), "--json"], files=files),
        Case(["pkg", "set", 'name="new"', "--json"], files=files),
        Case(["pkg", "set", "scripts.test=echo ok"], files=files),
        Case("pkg set tag=foo", executable=("project/package.json",), files=files),
        Case("pkg set tag=foo", files={"project/src.json": "{}"}, links={"project/package.json": "src.json"}),
    ])
    for key in ["__proto__", "constructor", "prototype", "nested.__proto__", "foo[prototype]"]:
        cases.append(Case(["pkg", "set", "name=changed", key + ".x=new", "--force"], files=files))
        cases.append(Case(["pkg", "delete", key + ".x"], files=files))
    for text in ["{}", "{}\n", "{ }", '{"name":"test"}', '{"name": "test"}\n',
                 '{\n    "name": "test"\n}', '{\r\n\t"name":"test"\r\n}\r\n',
                 '\ufeff{"name":"a"}', '{"name":"x","foo":true,"_extra":{"nested":"untouched"}}',
                 '{"dependencies":{"z":"1","a":"2","f":"5"},"optionalDependencies":{"a":"1"},'
                 '"devDependencies":{"z":"5","a":"1"},"peerDependencies":{"z":"3"}}',
                 '{"scripts":{"bad":true}}', '{"workspaces":{"packages":["a"]}}', "{"]:
        for args in ["pkg set tag=foo", "pkg delete missing"]:
            cases.append(Case(args, files={"project/package.json": text}))
    for args in ["pkg set x=y", "pkg delete missing", "pkg set", "pkg delete"]:
        cases.append(Case(args))
    for args in ["pkg set tag=foo --workspaces", "pkg set name=foo -w xx", "pkg delete version -w pkgs",
                 "pkg delete flags[0] -w aa", "pkg set a.b.c=3 --json -w @scope/b",
                 "pkg set name=foo --workspaces --include-workspace-root", "pkg delete name -w missing"]:
        cases.append(Case(args, files=workspaces()))
    # Per-workspace save order: the first manifest is persisted before the second fails.
    cases.append(Case("pkg set test.nested=bad -w aa -w @scope/b", files=workspaces()))
    root = {"name": "foo", "version": "1.1.1"}
    cases.extend([
        Case(["pkg", "set", "description=Awesome stuff"], files=project(root)),
        Case("pkg set keywords[]=bar keywords[]=baz", files=project({**root, "keywords": ["foo"]})),
        Case(["pkg", "set", "bin.foo=foo.js", "scripts.test=node test.js"], files=project(root)),
        Case("pkg set tap[test-env][0]=LC_ALL=sk", files=project(root)),
        Case("pkg delete version", files=project(root)),
        Case("pkg delete version description", files=project({**root, "description": "awesome"})),
        Case("pkg delete info.foo.bar[0].baz",
             files=project({**root, "info": {"foo": {"bar": [{"baz": "deleteme"}]}}})),
    ])
    cases.extend(sparse_cases())
    return cases


def check_pkg_sequences(npm, binary, isolated_env):
    """Replay pkg.js 'set --json' and 'workspaces > set' without resetting files between edits."""
    def replay(initial, steps):
        files = {path: json.dumps(pkg) for path, pkg in initial.items()}
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td) / "fixture"
            expected = []
            for original in (True, False):
                root.mkdir()
                cwd, env = fixture(Case([], files=files), root, isolated_env)
                for number, (args, manifests) in enumerate(steps):
                    cmd = reference_command(npm, args) if original else [binary]
                    p = subprocess.run(guard([], [*cmd, *args]), cwd=cwd, env=env,
                                       stdin=subprocess.DEVNULL, capture_output=True, timeout=40)
                    state = snapshot(root)
                    observed = (p.returncode, p.stdout, p.stderr, state)
                    if p.returncode or p.stdout or p.stderr:
                        raise AssertionError((args, observed))
                    if original:
                        expected.append(observed)
                    elif observed != expected[number]:
                        raise AssertionError((args, expected[number], observed))
                    for path, manifest in manifests.items():
                        actual = json.loads(state[path][2])
                        if not json_equal(manifest, actual):
                            raise AssertionError((args, path, manifest, actual))
                shutil.rmtree(root)

    path = "project/package.json"
    pkg = {"name": "foo", "version": "1.1.1"}
    initial = {path: pkg}
    steps = []
    for assignment, changes in [
        ("private=true", {"private": True}),
        ("tap.timeout=60", {"tap": {"timeout": 60}}),
        ('foo={ "bar": { "baz": "BAZ" } }', {"foo": {"bar": {"baz": "BAZ"}}}),
        ('workspaces=["packages/*"]', {"workspaces": ["packages/*"]}),
        ('description="awesome"', {"description": "awesome"}),
    ]:
        pkg = {**pkg, **changes}
        steps.append((["pkg", "set", assignment, "--json"], {path: pkg}))
    replay(initial, steps)

    initial = workspace_manifests()
    funded, deleted = initial.copy(), initial.copy()
    for member, pkg in initial.items():
        if member != path:
            funded[member] = {**pkg, "funding": "http://example.com"}
            deleted[member] = {"name": pkg["name"], "funding": "http://example.com"}
    replay(initial, [
        (["pkg", "set", "funding=http://example.com", "--workspaces"], funded),
        (["pkg", "delete", "version", "--workspaces"], deleted),
    ])
    print("pkg: 5 JSON assignments and 2 workspace edits match after each write.")


def fix_cases():
    # test/lib/commands/pkg.js "fix" plus the package-json fixSteps.
    cases = [Case("pkg fix"), Case("pkg fix --workspaces", files=workspaces()),
             Case("pkg fix -w aa --include-workspace-root", files=workspaces())]
    for fields in [
            {}, {"name": "foo ", "version": "v1.1.1"}, {"name": "@org/name"},
            {"name": "fs", "version": "1.0.0"}, {"name": "path", "version": "bad"},
            {"name": ".bad"}, {"name": "invalid name"}, {"name": "node_modules"},
            {"name": "favicon.ico"}, {"name": "Test-App"}, {"name": "a+b"}, {"name": "@org/"},
            {"name": 42}, {"version": 1}, {"version": "bad"}, {"version": "v01.2.3-rc.01+test"},
            {"name": "ok", "scripts": {"hello": "./node_modules/.bin/foo hi", "bad": 5}},
            {"scripts": {"x": "node_modules/.bin/eslint .", "y": ".\\node_modules\\.bin\\test"}},
            {"scripts": False}, {"bundleDependencies": True, "dependencies": {"a": "1", "b": "2"}},
            {"bundleDependencies": False}, {"bundleDependencies": {"a": 1}}, {"bundleDependencies": "bad"},
            {"name": "foo", "bin": "./foo.js"}, {"name": "foo ", "bin": "./foo"},
            {"name": "@org/a", "bin": "./bin/x.js"}, {"bin": "foo.js"}, {"bin": ["a", "b/c"]},
            {"bin": {"../bin": "../../p", "bad": 4, "a": "../", "b": "C:\\abc\\foo"}},
            {"dependencies": ["foo@1", "bar@^2", "baz >=1", "ab", False]},
            {"devDependencies": "one@2,two@3"}, {"dependencies": {"foo": None, "bar": 3}},
            {"dependencies": {"something": "user/repo", "abc": "github:npm/cli#v1"}},
            {"optionalDependencies": ["foo@2", "bar@3"]}, {"dependencies": False},
            {"name": "keep", "_id": "keep-me", "custom": {"x": "y"}, "peerDependencies": {"x": 4}},
            {"repositories": ["org/repo"]}, {"repository": {"type": "git", "url": "org/repo"}}]:
        cases.append(Case("pkg fix", files=project(fields)))
    for url in ["user/repo", "github:user/repo", "bitbucket:user/repo", "gitlab:user/repo",
                "gitlab:group/org/project", "gist:abc", "https://github.com/org/repo",
                "https://github.com/org/repo.git#v1", "git://github.com/nodejs/node.git",
                "git@github.com:user/repo.git", "ssh://git@github.com/org/repo.git",
                "git+https://example.test/u/p.git", "file:./repo", "https://example.test"]:
        cases.append(Case("pkg fix", files=project({"repository": url})))
    cases += [
        Case("pkg fix --json", files=project({"name": "bad name"})),
        Case("pkg fix --silent", files=project({"name": "fs", "bin": "missing"})),
        Case("pkg fix", files=project({"name": "foo", "bin": "bin/foo"}) | {"project/bin/foo": "test"}),
        Case("pkg fix", files={"project/package.json": "{\n  \"name\": \"foo \"\n}\n"}),
    ]
    return cases


def dependency_order_cases():
    # lib/commands/pkg.js set/delete call @npmcli/package-json
    # lib/update-dependencies.js. Inputs include equivalent ICU weights.
    groups = ("dependencies", "optionalDependencies", "devDependencies", "peerDependencies")
    orders = (
        ["Z", "a", "b", "A", "B", "z", "a-", "a_"],
        ["@", "a", "_pkg", "pkg.1", "-pkg", "pkg-1", "pkg_1", "@s/pkg"],
        ["0", "9", "10", "01", "1", "a10", "a1", "a2"],
        ["z", "é", "a", "e\u0301", "E", "ø", "x", "Ξ"],
        ["𐐀", "😀", "中", "ß", "ss", "e", "ẞ", "Ż"],
        ["@s/Z", "@s/a", "@s/Ä", "@s/a\u0308", "@s/ä", "@s/_", "@s/-"],
        ["x", "Ｘ", "K", "K", "k", "가", "가", "가A"],
        ["A-", "a-", "A", "a", "A1", "a1", "_", "X"],
    )
    for names in orders:
        for order in (names, names[::-1]):
            original = {name: "1." + str(i) + ".0" for i, name in enumerate(order)}
            for group in groups:
                manifest = {"name": "ordering", "version": "1.0.0", group: original, "keep": True}
                for args in (["pkg", "set", "description=edited"], ["pkg", "delete", "keep"],
                             ["pkg", "set", group + ".middle=latest"]):
                    yield Case(args, files=project(manifest))
            overlap = {"name": "ordering", "dependencies": original, "peerDependencies":
                       {k: "*" for k in order[::2]}, "optionalDependencies": {k: "2" for k in order[:2]}}
            yield Case(["pkg", "delete", "missing"], files=project(overlap))
            extra = {**workspaces(), "project/pkgs/a/package.json": json.dumps(dict(overlap, name="aa"))}
            yield Case(["pkg", "set", "description=fixed", "-w", "aa"], files=extra)
            for group in groups:
                yield Case(["pkg", "set", "--json", group + "=" + json.dumps(original)],
                           files=project({"name": "ordering"}))
