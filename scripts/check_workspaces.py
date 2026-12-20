"""Port config/test/index.js "workspaces" and exercise workspace discovery failures."""

import json

from check_cli import Case
from check_completion import candidate


def tree(patterns, *, duplicate=False):
    return {
        "project/package.json": json.dumps({"name": "root", "workspaces": patterns}),
        "project/packages/one/package.json": '{"name":"one","scripts":{"one-test":"exit 27"}}',
        "project/packages/two/package.json": json.dumps({"name": "one" if duplicate else "two"}),
    }


def discovery_cases():
    base = tree(["./packages/*"])
    one = "project/packages/one"
    cases = [Case(args, one, files=base) for args in [
        "root", "prefix", "root --no-workspaces", "root --global", "prefix --location=global",
        "prefix --prefix ./", "root --workspace ../two", "root --workspaces", "root -w two",
        "root --workspace=x --no-workspaces",
    ]]
    for args in ["root", "prefix", "root --json", "-v", "prefix --no-workspaces", "root -C ."]:
        cases.append(Case(args, one, files=base | {
            one + "/.npmrc": "mystery=42\nglobal=true\n", "project/.npmrc": "global=false\n"}))
    for patterns in [["packages/**"], ["packages/{one,two}"], ["/packages/*"], ["packages/?ne"],
                     ["packages/[ot]*"], ["packages/*", "!packages/one"], ["packages/*", "!packages/one/**"],
                     ["packages/*", "!packages/one", "packages/one"], ["!!packages/one"],
                     ["**/one"], ["*/two"], ["!packages/one"], [], {"packages": ["packages/*"]},
                     {"other": []}, "invalid", [123], None]:
        cases.append(Case("prefix", one + "/src/nested", files=tree(patterns)))
    for patterns in [["packages/*"], ["packages/two", "packages/one"], ["packages/*", "!packages/two"],
                     ["packages/*", "packages/one"]]:
        cases.append(Case("root", one, files=tree(patterns, duplicate=True)))
    cases += [
        Case("prefix", one, files=base | {"project/packages/package.json": "{"}),
        Case("prefix", one, files=base | {one + "/package.json": "{"}),
        Case("root", one, files=base | {"project/packages/two/package.json": "{"}),
        Case("root", one, files=base | {"project/.npmrc": "global=true\n"}),
        Case("prefix", one, files=base, env={"npm_config_workspaces": "false"}),
        Case("prefix", one, files=base, env={"npm_config_workspace": "../two"}),
        Case("prefix", one, files=base | {"project/packages/package.json": '{"workspaces":["*"]}'}),
        Case("prefix", one, files=base | {"project/packages/package.json": '{"workspaces":["two"]}'}),
        Case("prefix", one, files=base | {"project/packages/package.json": '{"workspaces":false}'}),
        Case("prefix", one, files=base | {"project/packages/.missing/package.json": "{"}),
        Case("root", one, files=tree(["**"]), dirs=(one + "/node_modules",)),
        Case("root", one, files=base, links={"project/packages/also": "one"}),
    ]
    comp = candidate(["npm", "run", "one"])
    cases.append(Case(comp.args, one, files=base, env=comp.env))
    return cases


def check_selection(npm, env, binary):
    # test/lib/utils/get-workspaces.js, including the six named package directories,
    # parent path variants, inclusion of the root and the two empty-result errors.
    from pathlib import Path
    from tempfile import TemporaryDirectory
    from check_data import check_values

    with TemporaryDirectory(dir=npm.parent) as temp:
        base = Path(temp)

        def package(path, name, **fields):
            path.mkdir(parents=True, exist_ok=True)
            content = dict(name=name, version="1.0.0", **fields)
            (path / "package.json").write_text(json.dumps(content))

        root = base / "root"
        package(root, "x", workspaces=["packages/*", "nested/lib/*"])
        for letter in ["a", "b", "c", "d", "e", "noscripts"]:
            package(root / "packages" / letter, letter)
        package(root / "nested/lib/pkg", "@example/child")
        package(base / "empty", "empty")
        package(base / "invalid", "bad", workspaces=True)
        package(base / "duplicate", "dup", workspaces=["*"])
        for letter in ["d1", "d2"]:
            package(base / "duplicate" / letter, "same")
        cases = []

        def add(path, cwd, filters):
            for include in (True, False):
                cases.append(json.dumps(dict(root=str(path), cwd=str(cwd), filters=filters, include=include)))

        for filters in [[], ["a", "b"], ["b", "a"], ["a", "b", "a"], ["packages/c"],
                        ["./packages/c"], [str(root / "packages/c")], ["packages"],
                        ["./packages/"], [str(root / "packages")], ["missing"], ["missing", "another"],
                        ["missing", "d"], ["@example/child"], ["nested/lib"], ["nested/*"],
                        ["packages/*"], ["./packages/**"], ["*"], ["packages", "c", "noscripts"],
                        ["packages/a", "b", "packages"], ["./packages/a/"], ["."], ["x"]]:
            add(root, root, filters)
        for cwd in [base, root / "packages/a", root / "packages"]:
            for filters in [["a"], ["packages"], ["../b"], ["."], [".."], ["./a"],
                            ["../packages"], [str(root / "packages")], ["@example/child"]]:
                add(root, cwd, filters)
        for folder in ["empty", "invalid", "duplicate"]:
            add(base / folder, base / folder, [])
        check_values(npm, env, binary, "workspaces", cases, r"""
          const getWorkspaces = require('./lib/utils/get-workspaces.js')
          const {relative} = require('node:path')
          ;(async () => {
            const results = []
            for (const input of inputs) {
              const {root, cwd, include, filters} = JSON.parse(input)
              process.chdir(cwd)
              const relativeFrom = relative(root, cwd).startsWith('..') ? root : cwd
              try {
                results.push([...(await getWorkspaces(filters, {
                  path: root, includeWorkspaceRoot: include, relativeFrom,
                }))])
              } catch (err) {
                results.push([err.code || '', err.message])
              }
            }
            console.log(JSON.stringify(results))
          })()
        """)
