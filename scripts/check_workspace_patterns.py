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
        check_values(npm, env, binary, "workspaceDisk", link_cases(Path(temp)), DISK_JS, deny_tcp=True)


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


def sibling_orders():
    # path-scurry prepends siblings read by glob. Canonically equivalent
    # names keep that tie order after the subsequent localeCompare.
    for names in (["z", "é", "e\u0301", "ab"], ["u", "Å", "Å", "A\u030a", "a"],
                  ["가", "가", "하", "하", "z"], ["x", "K", "K", "k", "ß"],
                  ["ü", "u\u0308", "a", "Å", "A\u030a", "z"]):
        for order in (names, names[::-1], names[1:] + names[:1]):
            for rules in (["p/*"], ["p/**"], ["p/*", "p/é"], ["p/é", "p/*"], ["p/?", "p/*"]):
                yield order, rules
    for group in (["é", "e\u0301"], ["Å", "Å", "A\u030a"], ["가", "가"], ["K", "K"]):
        for names in (group, group[::-1], group[:1], group[1:]):
            order = ["a", *names, "z"]
            for label in group:
                raw = "p/" + label
                for rules in ([raw, "p/*"], ["p/*", raw], [raw, "p/?", "p/*"]):
                    yield order, rules
            for priority in (group, group[::-1]):
                yield order, ["p/" + name for name in priority] + ["p/z"]


def sibling_cli():
    from check_cli import Case
    for order, rules in sibling_orders():
        project = {"project/package.json": json.dumps(dict(name="root", workspaces=rules))}
        for index, name in enumerate(order):
            project["project/p/" + name + "/package.json"] = json.dumps(
                dict(name=f"pkg-{index}", version="1.0.0"))
        yield Case("pkg get name --workspaces", files=project)
        yield Case("pkg get version --workspaces --include-workspace-root --json", files=project)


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


SELECTION_JS = r"""
    const get = require('./lib/utils/get-workspaces.js')
    const {relative} = require('node:path')
    ;(async () => {
      const results = []
      for (const input of inputs) {
        const {root, cwd, include, filters} = JSON.parse(input)
        process.chdir(cwd)
        const relativeFrom = relative(root,cwd).startsWith('..') ? root : cwd
        try {
          results.push([...await get(filters, {
            path:root, includeWorkspaceRoot:include, relativeFrom,
          })])
        } catch (err) {
          results.push([err.code || '', err.message])
        }
      }
      console.log(JSON.stringify(results))
    })()
"""


def selection_tree():
    workspaces = ["p/*", "q/*", "lib/*/*", "p/.*", ".team/*", "top", "p/a/*", "p1/*", "p3/*"]
    names = {"p/a": "first", "p/b": "second", "q/a": "@scope/first", "lib/a/b": "deep",
             "lib/y/c": "last", "p/.z": "hidden", ".team/row": "row", "top": "top",
             "p/a/j": "inner", "p1/n": "n1", "p3/n": "n3"}
    packages = {"package.json": json.dumps(dict(name="top", version="1.0.0", workspaces=workspaces))}
    for i,(path,name) in enumerate(names.items()):
        packages[path + "/package.json"] = json.dumps(dict(name=name, version=f"1.0.{i+1}"))
    return packages


def filters(root):
    simple = ["", ".", "..", "*", "?", "**", "#p", "!p", "!!p", "!q", "!!", "p", "q", "p/",
              "./p", "./p/", "./p//", "../p", "p/a", "p//a", "p/a/", "p/./a", "p/../p", "p/*",
              "p/**", "./p/**", "./**", "*/a", "./*/a", "./*", "./", ".team", ".*", ".team/*",
              "p/.z", "./p/.z", "p/[.]z", "*/*", "**/*", "**/a", "lib/**", "lib/*", "lib/{a,y}",
              "./lib/{a,y}", "./lib/@(a|y)", "lib/!(y)", "lib/!(a)", "lib/@(a|y)", r"lib\*",
              "@(p|q)", "?(p|q)", "+(p|q)", "!(p)", "{p,q}", "{p1,p3}", "p{1..3}", "p[0-9]",
              "[pq]", "[!q]", "[[:alpha:]]", "p[[:digit:]]", "../q", "../../lib", "../*",
              "../{p,q}", "../@(p|q)", "../b", "../a", "../a/j", "../**", "..//*", "../..",
              "@scope/first", "first", "row", "inner", "top", "n1", "last", "missing",
              str(root), str(root/"p"), str(root/"p"/"a"), str(root/"lib"/"*"), str(root/"p"/".z")]
    return ([[name] for name in simple] + [[], ["q", "p", "q"], ["second", "p", "first"],
            ["n3", "lib/@(a|y)", "{p,q}"], ["missing", "none"], ["top", "lib", "first"],
            ["./lib/{a,y}", "p/a", "lib/*"], ["@scope/first", "p/a", "q/a"], ["!p", "p"]])


def selection_cases(base):
    root = base / "members"
    for loc,data in selection_tree().items():
        file = root/loc
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(data)
    cases = []
    for cwd in [root, root/"p", root/"p"/"a", root/"lib", root/"p"/"a"/"j", base]:
        for choices in filters(root):
            for include in [False, True]:
                cases.append(json.dumps(dict(root=str(root),cwd=str(cwd),filters=choices,include=include)))
    return cases


def check_filters(npm, env, binary):
    from pathlib import Path
    from tempfile import TemporaryDirectory
    with TemporaryDirectory(dir=npm.parent) as temp:
        cases = selection_cases(Path(temp))
        for start in range(0, len(cases), 240):
            check_values(npm, env, binary, "workspaces", cases[start:start+240], SELECTION_JS, deny_tcp=True)



def filter_cli():
    from check_cli import Case
    packages = {"project/" + name: body for name,body in selection_tree().items()}
    cases = []
    for cwd in ["project", "project/p/a", "project/p/a/j"]:
        for selection in [["p{1..3}"], ["+(p|q)"], ["[[:alpha:]]"], ["!p"], ["!!q"], ["@(p|q)"],
                          ["lib/!(y)"], ["lib/@(a|y)"], ["."], ["../*"], ["../b"], ["../@(a|b)"],
                          ["../**"], ["./*"], ["./p//"], ["./**"], ["**/a"], ["@scope/first"],
                          ["!p", "p"], ["p", "second", "q", "first"], ["n3", "p{1..3}", "missing"],
                          ["missing", "none"], ["top"], ["./lib/{a,y}"], ["p[[:digit:]]"]]:
            flags = [part for arg in selection for part in ("-w",arg)]
            for include in [[],["--include-workspace-root"]]:
                cases.append(Case(["pkg","get","name","version",*flags,*include], cwd, files=packages))
    for cwd in ["project", "project/p/a"]:
        for choice in ["!p", "lib/!(a)", "p{1..3}", "./*", "missing", "../b", "top"]:
            for verb,field in [("set","private=true"), ("delete","version")]:
                cases.append(Case(["pkg",verb,field,"-w",choice], cwd, files=packages))
    return cases



def link_cases(base):
    root = base / "linked"
    make_tree(root, ["", ".data", ".data/a", ".data/a/deep", ".data/b", ".other", ".other/y",
                     "p/plain", "p/plain/end", "q/more/child", "r/head"])
    (root/"alias").symlink_to(".data", target_is_directory=True)
    (root/"p/dir").symlink_to("../.data", target_is_directory=True)
    (root/"q/more/ref").symlink_to("../../.other", target_is_directory=True)
    (root/".data/next").symlink_to("../.other", target_is_directory=True)
    (root/"p/self").symlink_to(".", target_is_directory=True)
    (root/"missing").symlink_to("nonexistent", target_is_directory=True)
    (root/"p/text").symlink_to("../package.json")
    rules = [["alias","p/dir"],["alias/a","p/dir/a"],["p/*","alias/*"],["**","alias/**"],
             ["**/*","!p/self/**"],["**/*","!p/self","!alias"],["p/**","!p/dir"],["alias/*","!alias/a/**"],
             ["p/dir/**","!p/dir/a"],["p/**","q/**"],["q/more/ref","**/ref"],["p/dir","p/dir/**/deep"]]
    for prefix in ["alias", "p", "p/dir", "p/self", "p/*", "q", "q/more", "q/more/ref", "missing", "**"]:
        for suffix in ["", "/*", "/*/*", "/**", "/**/*", "/**/*/*", "/**/a", "/a", "/a/deep", "/**/deep",
                       "/**/b", "/**/next/**", "/**/y", "/next/*", "/**/ref/*", "/self/plain", "/self/**",
                       "/dir/**", "/**/dir", "/**/dir/*", "/**/dir/**", "/**/self/plain", "/**/child"]:
            rules.append([prefix+suffix])
    return [json.dumps([str(root),item]) for item in rules]


def link_cli():
    from check_cli import Case
    base = ["p/plain", "p/plain/end", ".data", ".data/a", ".data/a/deep", ".other", ".other/y"]
    packages = {"project/" + path + "/package.json": json.dumps(dict(name=f"w{i}", version=f"2.0.{i}"))
                for i,path in enumerate(base)}
    links = {"project/alias": ".data", "project/p/dir": "../.data", "project/p/self": ".",
             "project/.data/next": "../.other", "project/dangling": "none",
             "project/p/file": "../package.json"}
    for rules in [["alias/*"], ["alias/**"], ["alias/**/deep"], ["alias/next/*"], ["alias/a", "p/dir/a"],
                  ["p/dir/*"], ["p/self/plain"], ["p/**/a"], ["p/**/dir/*"], ["**/dir/**"],
                  ["**"], ["**/*"], ["p/**"], ["p/self/**"], ["p/dir/**", "!p/dir/next/**"],
                  ["dangling/*"], ["p/file"], ["p/dir/a", "p/dir/next/*"], ["alias", "p/dir"]]:
        files = packages | {"project/package.json": json.dumps(dict(name="root", workspaces=rules))}
        for args in ["pkg get name --workspaces", "pkg get version --workspaces --json",
                     "pkg set description=local --workspaces", "pkg delete version -w p/dir/a"]:
            yield Case(args, files=files, links=links)
        yield Case("prefix", "project/.data/a/src", files=files, links=links)
