"""pkg.js and workspace integration. Only temporary projects are ever modified."""

import json

from check_cli import Case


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
    return cases
