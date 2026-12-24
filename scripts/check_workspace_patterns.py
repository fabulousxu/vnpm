"""Compare declaration order and virtual matches to @npmcli/map-workspaces."""

import json
from check_data import check_values


def path_keys():
    parents = ["p", "q", "x/r", ".group", "z", "@scope"]
    names = ["1", "a", "b", "a2", "c", "abc", "foobar", "test.a", ".a", ".e", "九", "🚀", "é"]
    return (["", "p", "p/a/j", "p/a/.e", "p/node_modules/f", "node_modules/pkg",
             "node_modules/@scope/name", "q/b/y", "r", "x", "x/r", "root", "../pkg", "a#b", "#p",
             "literal*", "ab.c", ".group/child", "lib/@scope/g", "n1", "n01", "n02"] +
            [f"{parent}/{name}" for parent in parents for name in names])


def components():
    return ["*", "**", "?", "??", "[a-c]", "[!a-c]", "[^b]", "[[:digit:]]",
            "[[:alpha:]]*", "[a-z]*", "[.]e", ".*", ".?", "{a,b}", "{a..c}", "{c..a}",
            "{01..09..2}", "{*a*,*b*,?}", "{a,{b,c}}", "!(b)", "!(b)*", "!(abc|a2)", "@(a|b)",
            "@(.e|a)", "@(.*|b)", "@(*|a)", "?([a-z])", "+(a|b|c)", "a*(b|c)",
            "a?(b|c)", "*(a|b|c)", "*a*", "a[1-9]", "[a]", "*.*", "🚀", "九", "[九]", "?bc",
            "@([a-z]*|[[:digit:]])", "a!(bc)", "a+(b|c)", "@(*)", "+(*)", "?(*)", "*(*)", "*?(a)", "?(a)*", "*[[:digit:]]", "[[:punct:]]*"]


def expressions():
    return (["", ".", "!", "!!", "*", "**", "***", "*/", "p", "p/**", "p/*", "p/**/",
             "p/**/**", "p/a/**", "p/**/a/**", "**/node_modules/**", "./p/*", "p/./*", "p//?",
             "p/ghost/../*", "../*", "q/../p/*", "p//a", "#p", r"\#p", r"literal\*", r"p\*",
             "{p/a,q/b}", "{p,q}/{a,b,c}", "p/@(a|c)/**", "**/a/**/j", "{p,q}/**/a", "**/*/*",
             "x/**/**/b", "**/.e", "**/.*", "!!p/**", "!p/*", "!(p)", r"p/\*", "p/{,a}", "n{01..03}"] +
            [f"{parent}/{part}" for parent in ["p", "*", "**", "{p,q}", "x/r"] for part in components()])


def declarations():
    base = [["**"], ["p/*", "q/*"], ["**/*"], ["p/**", "q/**"], ["q/*", "p/*", "p/a"]]
    for value in [[], None, {}, False, 9, 1.2, "p", [42], [None], [True, None],
                  {"packages": False}, {"packages": ["p/*", "q/*"]}, {"packages": [None]}]:
        yield value
    for rule in expressions():
        yield [rule]
    for sample in base:
        for neg in ["p/a", "p/a/**", "p/*", "**/a", "{p,q}/a", "p/!(b)", "p/[ab]", "p/a*"]:
            yield sample + ["!" + neg]
            for later in ["p/a", "p/a/j", "p/*", "q/a"]:
                yield sample + ["!" + neg, later]
                yield sample + ["!" + neg, "!" + neg, later]
                yield sample + ["!" + neg, "!p/**", "!p/a", later]


def matrix():
    targets = path_keys() + ["./p/a", "p/", "p//a", "p/a/", "p/a/j/", "p/node_modules/", "p/*",
                             "p/**", "p/./a", "p/..", "p/.", "p/x/../b", ".", "..", "/p", "/", "p/🚀/"]
    return [json.dumps([pattern, targets], ensure_ascii=False) for pattern in expressions()]


def locks():
    # Keep duplicate names, unnamed scoped folders and ignored link entries.
    packages = {key: {} for key in path_keys()}
    packages["p/1"] = {"name": "same"}
    packages["q/1"] = {"name": "same"}
    packages["node_modules/pkg"] = {"link": True, "resolved": "p/a"}
    for declaration in declarations():
        packages[""] = dict(name="root", workspaces=declaration)
        yield json.dumps(packages, ensure_ascii=False)


PATTERN_JS = r"""
    const {minimatch} = require('minimatch')
    console.log(JSON.stringify(inputs.map(input => {
      const [pattern, paths] = JSON.parse(input)
      return paths.map(p => minimatch(p, pattern))
    })))
"""

VIRTUAL_JS = r"""
    const map = require('@npmcli/map-workspaces')
    console.log(JSON.stringify(inputs.map(input => {
      try {
        const packages = JSON.parse(input)
        return [...map.virtual({cwd:'/sandbox', lockfile:{packages}})]
      } catch (err) {
        return [err.message]
      }
    })))
"""


def check_virtual(npm, env, binary):
    check_values(npm, env, binary, "workspacePatterns", matrix(), PATTERN_JS, deny_tcp=True)
    check_values(npm, env, binary, "workspaceVirtual", list(locks()), VIRTUAL_JS, deny_tcp=True)


DISK_JS = r"""
    const map = require('@npmcli/map-workspaces')
    ;(async () => {
      const result = []
      for (const input of inputs) {
        const [cwd, workspaces] = JSON.parse(input)
        try {
          result.push([...await map({cwd, pkg:{workspaces}})])
        } catch (err) {
          result.push([err.message])
        }
      }
      console.log(JSON.stringify(result))
    })()
"""


def make_tree(root, names, *, aliases=None):
    for i, loc in enumerate(names):
        path = root / loc
        path.mkdir(parents=True, exist_ok=True)
        name = (aliases or {}).get(loc, f"w{i}")
        pkg = dict(version="1.0.0")
        if name is not None:
            pkg["name"] = name
        (path / "package.json").write_text(json.dumps(pkg))


def directories():
    # Include parents with their own manifests to expose partial priority.
    return ["", "p", "p/a", "p/a/j", "p/b", "p/c", "p/1", "p/2", "p/a2", "p/A", "p/A2",
            "p/abc", "p/a-b", "p/a_b", "p/a.b", "p/a!b", "p/a b", "p/.a", "p/.e", "p/.e/foo",
            "p/name", "p/node_modules/f", "q/a", "q/b", "q/y/b", "q/.e/foo", "r", "x/r/b", "z",
            "node_modules/x", ".group/z", ".group/.e", "@scope/name", "n01", "n02", "n03"]


def disk_expressions():
    for item in [[], {}, None, True, "p", [False], [None], {"packages": ["q/*", "p/*"]},
                 {"packages": 4}, ["."], ["p", "."], ["**", "."], ["./p/*"], ["///p/*"],
                 [".//p//a"], ["p/./*"], ["p/ghost/../*"], ["p/a/.."], ["p/a/./j"],
                 ["p/a/j", "p/*"], ["p/*", "p"], ["p/**", "p/*"], ["p/b/**", "p/*"],
                 ["p/a/*", "p/*", "p"], ["**/*", "p"], ["**", "!p"], ["**", "!p/**"],
                 ["**", "!p/*/"], ["p/.*", "!p/a"], ["p/.*", "!p/.e/"], ["p/.*", "!p/*/"],
                 ["p/.*", "!p/.*"], ["**/.e"], ["**/.*/foo"], ["**/.e/**"], ["p/**/.e/*"],
                 ["p/*", "!p/a/**"], ["p/*", "!p/a/"], ["p/*", "!p/a", "p/a"],
                 ["p/*", "!p/a", "!p/a", "p/a"], ["!!p/*", "!!!p/b"], [r"p\*"], ["p/*/"],
                 ["@scope/*"], [".group/*"], [".group/.*"], ["*/node_modules/*"], ["**/j"],
                 ["{p/a,q/*}", "p/*"], ["p/**/j", "q/*", "p/**"], ["p/a/**/j", "p"],
                 ["p/{a,b}/*", "q/*", "p/*"], ["p/**/*", "q/*", "p/*"], ["n{01..03}"],
                 ["p/{a..c}"], ["p/[[:upper:]]*"], ["node_modules/f"], ["p/*", "!p/!(b)"]]:
        yield item
    for part in components():
        for parent in ["p", "*", "**", "{p,q}", "x/r"]:
            yield [f"{parent}/{part}"]
    for sample in [["p/*"], ["p/**"], ["q/*", "p/*"], ["**/*"]]:
        for negate in ["p/a", "p/a/**", "p/[ab]", "p/{a,b}", "**/a", "p/@(a|b)", "p/*/"]:
            for later in ["p/a", "p/a/j", "p/*", "q/a"]:
                yield sample + ["!" + negate, later]
                yield sample + ["!" + negate, "!p/**", later]


def disk_cases(base):
    root = base / "ordered"
    make_tree(root, directories(), aliases={"@scope/name": None, "n01": None})
    cases = [json.dumps([str(root), rules]) for rules in disk_expressions()]
    (root / "blank").mkdir()
    (root / "p" / "regular").write_text('no directory')
    duplicates = base / "duplicate"
    make_tree(duplicates, ["", "p/a", "p/b", "q/a", "q/b"],
              aliases={f"{parent}/{letter}": letter for parent in "pq" for letter in "ab"})
    for rules in [["*/*"], ["p/*", "q/*"], ["q/*", "p/*"], ["q/b", "q/a", "p/*"],
                  ["q/*", "!q/a", "p/*"], ["q/*", "!q/a", "!p/b", "p/*"],
                  ["p/*", "p/*", "p/a"], ["q/**/*", "q/**", "p/*"]]:
        cases.append(json.dumps([str(duplicates), rules]))
    return cases


def check_disk(npm, env, binary):
    from pathlib import Path
    from tempfile import TemporaryDirectory
    with TemporaryDirectory(dir=npm.parent) as temp:
        check_values(npm, env, binary, "workspaceDisk", disk_cases(Path(temp)), DISK_JS, deny_tcp=True)
        check_values(npm, env, binary, "workspaceDisk", unicode_cases(Path(temp)), DISK_JS, deny_tcp=True)


def cli_cases():
    from check_cli import Case
    # workspaces/config/test/index.js "workspaces" and test/lib/commands/pkg.js.
    paths = ["p", "p/a", "p/a/j", "p/c", "p/abc", "p/.e", "p/a.b", "p/a_b", "p/a-b", "p/01", "p/02", "q/a"]
    files = {"project/" + loc + "/package.json": json.dumps(dict(name=f"w{i}", version="1.1.0"))
             for i, loc in enumerate(paths)}
    cases = []
    for ws in [["p/+(a|b|c)"], ["p/a/j", "p/*"], ["p/**", "!p/a/**"], ["p/**", "!p/a"],
               ["p/*", "!p/a", "!p/a", "p/a"], ["p/*", "!p/a", "p/a"], ["p/[.]e"], ["p/.*"],
               ["p/{01..04}"], ["p/{a..c}"], ["p/{a,c}"], ["p/@(a|c)"], ["p/!(a)"], ["**/j"],
               ["p/./*"], [r"p\*"], ["p/x/../*"], ["p/*", "p"], ["p/abc", "q/*", "p/**/*"],
               ["**/.e"], ["p/@(.e|a)"], ["p/a/*", "q/*", "p/*"], ["p/*/"], ["p/**/j", "q/*", "p/*"]]:
        project = files | {"project/package.json": json.dumps(dict(name="root", workspaces=ws))}
        cases += [Case("pkg get name --workspaces", files=project),
                  Case("prefix", "project/p/a/src/deep", files=project),
                  Case("root", "project/p/.e/lib", files=project)]
    return cases


LOCALE_NAMES = ["A","a","B","b","C","c","x01","x1","x2","x10","a-B","a-b","a.b","a_b","a+b","a@b","a b","a!b","a$b","a~b","a=b",
       "å","é","É","ñ","ø","张","三","中","文","ロ","六","🦊","ä","😀","Ω","λ","ξ","σ","ß","ss","钟","流","子","文件夹","I","İ","ı","ç","2鞋","11鞋","z很","z也","Ée","x😃","x🚀","小明","‒","а","ℙ","①","②","１０","7","🐢","¥","Ⅲ","Я","√"]


def unicode_cases(base):
    root=base/"unicode"
    make_tree(root,[""]+[f"{p}/{name}" for p in ["p","q"] for name in LOCALE_NAMES])
    cases=[]
    for rule in [["p/*"],["q/*","p/*"],["p/?","q/??","p/*"],["p/[a-z]*"],["p/[[:alpha:]]*"],
                 ["p/[[:digit:]]*"],["p/@(子|å|σ|λ)"],["p/+(a|b)"],["p/!(a)"],["p/??"],
                 ["q/*","!q/[A-Z]*"],["p/😀","p/🐢","p/*"],["p/@", "q/*","p/🌿"],["p/[^a]*"]]:
        cases.append(json.dumps([str(root),rule]))
    conflicts = base / "collisions"
    labels = ["p/ə", "p/é", "p/😃", "p/Γ", "p/a", "p/文", "q/波", "q/空"]
    make_tree(conflicts, [""] + labels, aliases={loc: "same" for loc in labels})
    for rules in [["*/*"], ["p/Γ", "p/*"], ["q/*", "p/*"], ["p/*", "!p/文"]]:
        cases.append(json.dumps([str(conflicts), rules]))
    return cases


def locale_cli():
    from check_cli import Case
    paths = LOCALE_NAMES[::3] + ["a", "A", "ñ", "ø", "p2", "p10"]
    files = {"project/p/" + path + "/package.json": json.dumps(dict(name=f"w{i}", version="1.0.0"))
             for i,path in enumerate(paths)}
    cases = []
    for rules in [["p/*"], ["p/**"], ["p/?", "p/??", "p/*"], ["p/ñ", "p/*"], ["p/[[:alpha:]]*"],
                  ["p/*", "!p/ø"], ["p/!(ñ|A)"], ["p/[a-z]*", "p/*"], ["p/@(a|ñ|ø)", "p/*"]]:
        project = files | {"project/package.json": json.dumps(dict(name="root", workspaces=rules))}
        cases += [Case("pkg get name --workspaces", files=project),
                  Case("pkg get version --include-workspace-root --workspaces", files=project),
                  Case("prefix", "project/p/ñ/docs", files=project)]
    return cases
