"""Observable npm query behavior from test/lib/commands/query.js."""

import json

from check_cli import Case
from check_explain import example
from check_ls import files, installed, more


def missing_selectors():
    # Results in workspaces/arborist/lib/query-selector-all.js creates an
    # object per missing edge each time. Query.#queryTree then reads the
    # target of each item, which can itself be missing.
    atoms = ["*", ":scope", ":root", ":link", ":empty", ":private", ":overridden", ":invalid", ":deduped",
             ":extraneous", ":missing", ".bundled", ".dev", ".prod", ".peer", ".optional", ".workspace",
             "#x", "#absent", ":type()", ":type(registry)", ":type(directory)", ":type(range)",
             ":path(**)", ":path(x)", ":semver(1)", ":semver()", ":attr(x,[a])", "[name=x]", "[name]",
             ":is(:scope)", ":has(:scope)", ":has(:root)", ":has(> *)", ":not(:root)", ":not(:missing)",
             ":is(:missing)"]
    for suffix in atoms:
        for expression in [":missing{}", ":missing:has({})", ":is(:missing){}", ":missing:type(registry){}",
                           ":missing:is({})", ":missing:not({})", ":is(:missing{})"]:
            yield expression.format(suffix)
    for item in [":missing", ":is(:missing)", ":missing:type(registry)"]:
        for other in [item, "#a", ":missing", ":root", "*"]:
            for op in [", ", " > ", " ", " ~ ", " + "]:
                yield item + op + other
                yield other + op + item
    yield from [":missing:has(:missing)", ":missing:has(:scope):has(:scope)", ":missing:has(:root):has(:type(registry))",
                ":missing:is(:missing):not(:missing)", ":missing:has(:is(:missing))", ":is(:missing, :missing)",
                ":has(:missing:type(registry))", ":is(:missing, :scope)", ":not(:missing):missing"]


def missing_cases(ordered):
    actual = files({"": {"name": "root", "version": "1.0.0", "dependencies": {"a": "*", "x": "^4"}},
                    "node_modules/a": {"name": "a", "version": "1.0.0", "dependencies": {"z": "1.0.0"}}})
    queries = list(dict.fromkeys(missing_selectors()))
    if len(queries) != 385:
        raise AssertionError("missing selector coverage")
    for selector in queries:
        yield Case(["query", selector], env=ordered, files=actual)
    for selector, count in [(":missing, :missing", 4), (":missing:not(:missing)", 2), (":missing, #a, #a", 3)]:
        for n in (count, count - 1):
            yield Case(["query", selector, f"--expect-result-count={n}"], env=ordered, files=actual)

    # In :has the target may itself be a Link. The constructor is only
    # used if a missing edge exists somewhere in the inventory.
    for missing in (False, True):
        work = files({"": {"name": "app", "version": "1.0.0", "workspaces": ["pkg/*"]},
                      "pkg/a": {"name": "a", "version": "1.2.0", "dependencies": {"b": "1"}},
                      "pkg/b": {"name": "b", "version": "1.0.0",
                                "dependencies": {"x": "1"} if missing else {}}})
        links = {"project/node_modules/a": "../pkg/a", "project/node_modules/b": "../pkg/b"}
        for opts in [[], ["-w", "a"], ["--workspaces"], ["--include-workspace-root", "--workspaces"]]:
            for selector in [":has(> :missing)", ":has(> :missing):missing", ":link:has(:missing)",
                             ":root:has(:missing)", ":missing:has(:root)", ":missing, :missing"]:
                yield Case(["query", selector, *opts], files=work, links=links, env=ordered)


def cases():
    ordered = {"UV_THREADPOOL_SIZE": "1"}
    yield from missing_cases(ordered)
    for q in [":is", ":is()", ":has", ":has()", ":not", ":not()", ":has(:scope)",
              ":has(#none, > #foo)", "#none, ", "#none,", ",#none", "#none, > #foo",
              "#none,#foo", ":root, > *", ":root, :scope", ":not(:is())", " ", "> #foo"]:
        yield Case(["query", q], files=files(example()), env=ordered)
    for q in [None, "", "*", ":root", ":scope", ":root > *", ":root *", "#bar", ".dev", ":link",
              "#foo", ":empty", ":not(#foo)", ":missing", ":semver(^1)", ":semver()", ":semver",
              ":semver(),:semver()", ":has(:semver())", ":is(:semver())", '[name=":semver()"]',
              ":semver():bad",
              ":has(> #foo)", ":attr(dependencies,[bar])", ":type(registry)", ":path(**/bar)",
              "#bar:semver(2.0.0)", ":invalid", "#a, #foo", "foo", ".unknown", ":unknown", "[oops",
              ":semver(bad)", ":type", ":attr(foo)", ":semver(2.0.0,[version],unknown)"]:
        yield Case(["query"] + ([] if q is None else [q]), files=files(example()), env=ordered)
    for q in ["*", ":root", ":root > *", ":root *", "#a", "#sub", "#alias", "#bee", "#@org/c",
              ".prod", ".dev", ".peer", ".optional", ".dev.prod", ":type(alias)", ":type(range)",
              ":deduped", "#a + #b", "#a ~ *", ":is(#a,#deep) > #b", "#b:has(> #a)",
              ":not(:root)", ":attr(dependencies,[b])", ":semver(2.0.0,:attr(dependencies,[b]))"]:
        yield Case(["query", q], files=files(installed()), env=ordered)
    for flag in ["--expect-results", "--no-expect-results", "--expect-result-count=1",
                 "--expect-result-count=3", "--expect-result-count=0", "--expect-result-count=invalid",
                 "--no-expect-results --color=always", "--expect-results --silent", "--no-json"]:
        for q in ["#foo", "#bar", "#nothing"]:
            yield Case(["query", q, *flag.split()], files=files(example()), env=ordered)
    ws = next(more())
    for flag in ["", "--workspaces", "--no-workspaces", "-w b", "-w @org/c",
                 "-w b --include-workspace-root", "-w missing"]:
        for q in [":root", ":scope", ":scope > *", ".workspace", "*", ":link", "#b", ":deduped"]:
            yield Case(["query", q, *flag.split()], files=ws.files, links=ws.links, env=ordered)
    for q in ["*", ":scope", ":root", ":scope > *", ".workspace"]:
        yield Case(["query", q], files=ws.files, links=ws.links, cwd="project/lib/b", env=ordered)
        yield Case(["query", q, "-w", "b"], files=ws.files, env=ordered)
    for text in [None, "{", "{}", '{"lockfileVersion":5}', json.dumps({"lockfileVersion": 3, "packages": {
        "": {"name": "root", "dependencies": {"foo": "^1", "x": "*"}},
        "node_modules/foo": {"version": "1.0.0", "resolved": "https://test.invalid/foo.tgz",
                             "dependencies": {"bar": "2"}},
        "node_modules/bar": {"version": "2.0.0"},
    }})]:
        data = {} if text is None else {"project/package-lock.json": text}
        for q in ["*", ":scope > *", ":missing"]:
            yield Case(["query", q, "--package-lock-only"], files=data)
    for q in ["*", ":scope", ":missing", ":missing[name=missing]", ":root > :missing", ":invalid", ".bundled"]:
        yield Case(["query", q], files=files({
            "": {"name": "root", "dependencies": {"missing": "^2", "a": "1", "b": "latest"},
                 "bundleDependencies": ["a"], "optionalDependencies": {"optional": "1"}},
            "node_modules/a": {"name": "a", "version": "2.1.0", "dependencies": {"no": "v1.0.0"}}}))
    for q in ["*", "#a", ":scope > *", ":root *", ":link", ":deduped"]:
        yield Case(["query", q, "--global"],
                   files={"prefix/lib/node_modules/a/package.json": '{"name":"a","version":"1.0.0"}'})
        yield Case(["query", q, "--install-strategy=linked"], env=ordered,
                   files=files({"": {"name": "root", "version": "1.0.0", "dependencies": {"a": "1"}},
                       "node_modules/.store/a/node_modules/a": {"name": "a", "version": "1.0.0",
                                                              "dependencies": {"b": "1"}},
                       "node_modules/.store/b/node_modules/b": {"name": "b", "version": "1.1.0"}}),
                   links={"project/node_modules/a": ".store/a/node_modules/a",
                          "project/node_modules/.store/a/node_modules/a/node_modules/b":
                              "../../../../b/node_modules/b"})
    for q in ["*", ":scope", "#missing", ":empty"]:
        yield Case(["query", q])


def unicode_query_cases():
    for first, second in [
        ("ΣΟΣ", "σος"), ("É", "é"), ("Π", "π"), ("ß", "ss"),
        ("İ", "i\u0307"), ("K", "k"), ("Ａ", "a"), ("Ｊ", "ｊ"),
        ("e\u0301", "É"), ("𐐀", "𐐨"), ("ΆΣ", "άσ"), ("İΣ", "i\u0307ς"),
    ]:
        root = {"name": "app", "version": "1.0.0", "dependencies": {"need": "*"}}
        children = {"node_modules/" + name: {"name": name, "version": "1.0.0",
                        "description": text, "keywords": [text, "fixture"]}
                    for name, text in [("é", first), ("z", second), ("@scope/Ω", first + "-test"),
                                       ("a", "any-" + first), ("Ā", "any-" + first + "-test")]}
        package = {"project/package.json": json.dumps(root)}
        actual = {**package, **{f"project/{loc}/package.json": json.dumps(pkg) for loc, pkg in children.items()}}
        lock = {**root, "lockfileVersion": 3, "packages": {"": root, **children}}
        locked = {**package, "project/package-lock.json": json.dumps(lock)}
        for flags, files in (([], actual), (["--package-lock-only"], locked)):
            for selector in ["*", ":missing, *", f'[description="{second}"]', f'[keywords="{second}" i]',
                             *(f'[description{op}"{second}" i]' for op in ["=", "^=", "$=", "*=", "|=", "~="])]:
                yield Case(["query", selector, *flags], files=files, env={"UV_THREADPOOL_SIZE": "1"})
