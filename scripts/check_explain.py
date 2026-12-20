"""test/lib/commands/explain.js and utils/explain-dep.js over real on-disk projects."""

from check_cli import Case
from check_ls import files, installed, more


def example():
    return {"": {"dependencies": {"baz": "1"}},
            "node_modules/foo": {"name": "foo", "version": "1.2.3", "dependencies": {"bar": "*"}},
            "node_modules/bar": {"name": "bar", "version": "1.2.3"},
            "node_modules/baz": {"name": "baz", "version": "1.2.3", "dependencies": {"foo": "*", "bar": "2"}},
            "node_modules/baz/node_modules/bar": {"name": "bar", "version": "2.3.4"},
            "node_modules/baz/node_modules/extra": {"name": "extra", "version": "99.9999.999999",
                                                   "description": "extraneous package"}}


def explain_cases():
    # Keep the order in which Node completes sibling reads reproducible for shared parents.
    ordered = {"UV_THREADPOOL_SIZE": "1"}
    for args in ["", "missing", "a b c", "'bad name'", "bar", "bar@^1", "bar@2", "bar@3",
                 "bar foo", "bar@1 bar foo", "bar@latest", "baz", "extra", "node_modules/baz",
                 "./node_modules/baz/node_modules/bar/", r"'node_modules\bar'", "foo@1.2.3",
                 "foo@1 bar@1", "bar --package-lock-only", "."]:
        for mode in ["--color=always", "--json"]:
            yield Case(f"explain {args} {mode}", files=files(example()), env=ordered)
    for args in ["a", "b a", "a b deep", "deep", "sub", "alias", "bee", "node_modules/alias",
                 "d", "p", "@org/c", "@org/c@^1", "sample", "a sample", "a a a@1", "--legacy-peer-deps p"]:
        for mode in ["", "--json", "--color=always"]:
            yield Case(f"why {args} {mode}", files=files(installed()), env=ordered)
    ws = next(more())
    for args in ["b", "b -w b", "b -w @org/c", "b -w missing", "a", "@org/c", "d", "d -w @org/c",
                 "d --no-workspaces", "a --no-workspaces", "b --no-workspaces", "a -w b",
                 "b --workspaces", "lib/b", "node_modules/b"]:
        for mode in ["", "--json", "--color=always"]:
            yield Case(f"explain {args} {mode}", files=ws.files, links=ws.links, env=ordered)
    for arg in ["a", ".", "../../node_modules/a", "d", "b", "node_modules/d", "@org/c"]:
        yield Case(f"explain {arg} --json", cwd="project/lib/b", files=ws.files, links=ws.links, env=ordered)
    for value in ["{}", '{"name":"a"}', '{"version":"2.0.0"}', "{", "not json", None]:
        data = {"project/package.json": "{}"}
        if value is not None:
            data["project/node_modules/a/package.json"] = value
        for mode in ["", "--json"]:
            yield Case(f"explain node_modules/a {mode}", dirs=("project/node_modules/a",), files=data)
    for root in [{"bundleDependencies": ["baz"]}, {"overrides": {"bar": "1.2.3"}},
                 {"dependencies": {"bar": "2", "baz": "1"}}]:
        packages = example()
        packages[""].update(root)
        for args in ["bar", "foo", "baz", "extra"]:
            for mode in ["--color=always", "--json"]:
                yield Case(f"explain {args} {mode}", files=files(packages), env=ordered)
    for cmd in ["explain -g a", "explain --global --json b", "explain -g a --json"]:
        yield Case(cmd, files={"prefix/node_modules/a/package.json": '{"name":"a","version":"1.0.0"}',
                               "prefix/lib/node_modules/b/package.json": '{"name":"b","version":"2.0.0"}'})
    for cmd in ["explain baz", "why extra --json", "explain foo", "explain bar@2"]:
        yield Case(cmd, files=files(example()))
