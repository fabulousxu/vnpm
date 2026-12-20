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
