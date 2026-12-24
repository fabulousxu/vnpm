"""Workspace name spellings across ls, explain, query and both tree loaders."""

import json

from check_cli import Case
from check_ls import files


def member_pairs():
    return [
        ("foo", "bar"), ("foo", "Foo"), ("π", "Π"), ("é", "e\u0301"), ("K", "k"),
        ("@org/Bar", "@Org/Ｂar"), ("ＡＢ", "ab"), ("K", "ﬁ"),
    ]


def installed_links(targets):
    return {"project/node_modules/" + name: ("../../" if name.startswith("@") else "../") + path
            for name, path in targets.items()}


def selection_cases(root, members, packages, targets, scopes, specs):
    ordinary = {"": root, **members}
    disk = files({**ordinary, **packages})
    links = installed_links(targets)
    link_rows = {"node_modules/" + name: {"resolved": path, "link": True} for name, path in targets.items()}
    lock = {**root, "lockfileVersion": 3, "packages": {**ordinary, **packages, **link_rows}}
    locked = {**files(ordinary), "project/package-lock.json": json.dumps(lock)}
    # Match registration order across the separate process invocations.
    env = {"UV_THREADPOOL_SIZE": "1"}
    for scope in scopes:
        for command in (["ls", "--all", "--json"], ["query", ".workspace"], ["query", ":scope"],
                        ["query", ":scope > *"], ["query", "*"]):
            yield Case([*command, *scope], files=disk, links=links, env=env)
            yield Case([*command, *scope, "--package-lock-only"], files=locked, env=env)
        for spec in specs:
            yield Case(["explain", spec, "--json", *scope], files=disk, links=links, env=env)


def workspace_name_cases():
    for a, b in [("foo", "foo"), *member_pairs()[1:-1], ("omega", "other")]:
        root = {"name": "app", "version": "1.2.3", "workspaces": ["packages/*"]}
        path = "packages/member"
        member = {"name": a, "version": "2.0.0", "dependencies": {"dep": "*"}}
        packages = {"node_modules/dep": {"name": "dep", "version": "1.0.0"}}
        scopes = ([], ["-w", a], ["-w", path], ["--no-workspaces"], ["-w", b], ["--workspaces"])
        yield from selection_cases(root, {path: member}, packages, {b: path}, scopes, ["dep", a, b])


def workspace_pair_cases():
    for a, b in member_pairs():
        root = {"name": "app", "version": "1.2.3", "workspaces": ["packages/*"],
                "dependencies": {"root-dep": "*"}}
        members = {"packages/a": {"name": a, "version": "1.0.0", "dependencies": {"da": "*"}},
                   "packages/b": {"name": b, "version": "2.0.0", "dependencies": {"db": "*"}}}
        packages = {"node_modules/" + name: {"name": name, "version": "1.0.0"}
                    for name in ("da", "db", "root-dep")}
        scopes = ([], ["-w", a], ["-w", b], ["-w", b, "-w", a],
                  ["-w", a, "--include-workspace-root"], ["--workspaces"])
        targets = {pkg["name"]: path for path, pkg in members.items()}
        yield from selection_cases(root, members, packages, targets, scopes, ["da", "db", a, b])


def linked_name_cases():
    for a, b in member_pairs():
        for layout in ["alias", "virtual", "mixed", "declared", "both", "ordinary"]:
            root = {"name": "app", "version": "1.0.0", "workspaces": ["packages/*"]}
            if layout == "declared":
                root["dependencies"] = {a: "*"}
            first = {"name": a, "version": "1.0.0", "dependencies": {"dep": "*"}}
            second = {"name": b, "version": "2.0.0"}
            rows = {"": root, "packages/a": first, "node_modules/dep": {"name": "dep", "version": "1.0.0"}}
            targets = {}
            if layout in ("alias", "mixed", "both"):
                targets[b] = "packages/a" if layout == "alias" else "packages/b"
            if layout == "both":
                targets[a] = "packages/a"
            if layout == "ordinary":
                rows["node_modules/" + b] = second
            if layout in ("virtual", "mixed", "declared", "both"):
                rows["packages/b"] = second
            for scope in ([], ["-w", a], ["--workspaces"]):
                for command in (["ls", "--all", "--json"], ["query", "*"], ["query", ".workspace"],
                                ["query", ":scope"], ["explain", "dep", "--json"]):
                    yield Case([*command, "--install-strategy=linked", *scope], files=files(rows),
                               links=installed_links(targets), env={"UV_THREADPOOL_SIZE": "1"})


def cases():
    for matrix, total in [(workspace_name_cases, 624), (workspace_pair_cases, 672), (linked_name_cases, 720)]:
        rows = list(matrix())
        if len(rows) != total:
            raise AssertionError((matrix.__name__, len(rows), total))
        yield from rows
