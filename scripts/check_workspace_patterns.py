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
