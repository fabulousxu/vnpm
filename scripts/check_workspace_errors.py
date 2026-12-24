"""Workspaces in config/test/index.js and get-workspaces.js with invalid metadata."""

import json
from check_cli import Case


ROOT = dict(name="the-root", version="1.0.0", workspaces=["p/*"])


def project(pkg, child='{"name":"the-b","version":"2.0.0"}'):
    files = {"project/package.json": json.dumps(pkg),
             "project/p/a/package.json": '{"name":"the-a","version":"1.2.3"}'}
    dirs = ()
    if child is None:
        dirs = ("project/p/b/package.json",)
    else:
        files["project/p/b/package.json"] = child
    for args in ["pkg get name version --workspaces", "pkg get name --workspaces --json",
                 "pkg get --workspaces --include-workspace-root --json", "pkg get version -w the-a",
                 "pkg get name --workspaces --include-workspace-root",
                 "pkg get name --include-workspace-root -w missing"]:
        yield Case(args, files=files, dirs=dirs)
    for args in ["prefix", "prefix --json", "prefix --no-workspaces", "root", "pkg get name"]:
        yield Case(args, "project/p/a", files=files, dirs=dirs)


def errors():
    cases = []
    for rule in [None, True, False, {}, "invalid", [None], [False], [True], [1], ["p/*", None],
                 [[], None], ["p/*", {}], {"packages": False}, {"packages": [None]}, [], ["missing"],
                 ["p/*", "!p/b"], ["p/*", "!p/a"], ["p/*", "!p/*"]]:
        cases.extend(project(ROOT | dict(workspaces=rule)))
    for child in ["{", "", "not valid", "[", "null", "false", "true", "0", "3", '""', '"text"',
                  '["i"]', "{}", '{"name":"the-a"}', None]:
        cases.extend(project(ROOT, child))
    return cases



def names():
    cases = []
    for name in [None, "", False, 1, True, [], {}, "@bad/child", "  space  ", "@bad", "__proto__"]:
        cases.extend(project(ROOT, json.dumps({"name": name}, separators=(",", ":"))))
    for name in ["", None, False, 0, True, 7, [], {}, "the-a", "  spaces  "]:
        cases.extend(project(ROOT | dict(name=name)))
    cases.extend(project({k:v for k,v in ROOT.items() if k != "name"}))
    return cases


def typed_pairs():
    # Keys compare by JS type and, for compound values, by manifest identity.
    return [(1, "1"), (True, "true"), ([1], "1"), ([], []), ({}, {}), ([], ""),
            ([1, 2], [1, 2]), ({"n": 1}, {"n": 1}), (True, True), (9, 9),
            (None, "b"), (0, "a"), ("0", "1"), ("version", "workspaces"),
            ("__proto__", "constructor"), ("error", "message"), ([], [""]), (1.5, "1.5")]


def key_projects():
    for first,second in typed_pairs():
        for name in [None, first, "main"]:
            yield {"package.json": json.dumps(ROOT | dict(name=name)),
                   "p/a/package.json": json.dumps(dict(name=first, version="1.2.3")),
                   "p/b/package.json": json.dumps(dict(name=second, version="2.0.0"))}


def key_cli():
    cases = []
    for packages in key_projects():
        files = {"project/" + name: data for name,data in packages.items()}
        for args in ["pkg get version --workspaces", "pkg get name --workspaces --json",
                     "pkg get --workspaces --include-workspace-root --json", "pkg get version -w 1",
                     "pkg get name -w p/a --include-workspace-root", "pkg get name -w true --json",
                     "pkg get name -w p/b -w p/a --json", "pkg get name -w 1.5"]:
            cases.append(Case(args, files=files))
    return cases


def key_matrix(base):
    cases = []
    for i,packages in enumerate(key_projects()):
        root = base / f"keys-{i}"
        for name,data in packages.items():
            file = root/name
            file.parent.mkdir(parents=True,exist_ok=True)
            file.write_text(data)
        for filters in [[], ["1"], ["true"], ["a"], ["p/a"], ["p/b", "p/a"],
                        ["missing"], ["[object Object]"], ["1,2"], ["1.5"], ["./p"]]:
            for include in [False, True]:
                cases.append(json.dumps(dict(root=str(root),cwd=str(root),filters=filters,include=include)))
    return cases


def check_keys(npm, env, binary):
    from pathlib import Path
    from tempfile import TemporaryDirectory
    from check_data import check_values
    from check_workspace_patterns import SELECTION_JS
    with TemporaryDirectory(dir=npm.parent) as temp:
        cases = key_matrix(Path(temp))
        for start in range(0,len(cases),240):
            check_values(npm, env, binary, "workspaces", cases[start:start+240], SELECTION_JS, deny_tcp=True)
