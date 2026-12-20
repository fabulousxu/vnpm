"""Search endpoint, libnpmsearch options and npm CLI stream formatting."""

from check_cli import Case
from mock_registry import Reply


def packages():
    return [
        {"name": "@org/ab-cowboys", "version": "2.3.0", "date": "2019-09-27T23:00:04-04:00",
         "description": "AB test with CowBoys and boy", "maintainers": [{"username": "Jane"}],
         "publisher": {"username": "Alice"}, "keywords": ["test", "cowboys", "AB"]},
        {"name": "test", "version": "0.1.0", "date": "2021-01-02", "description": "A\tB",
         "maintainers": [{"username": "bob"}, {"username": "NLF"}], "keywords": "ab,  npm cli,test"},
        {"name": "ab", "version": "1.2.3", "date": None, "maintainers": []},
        {"name": "libnpmversion", "version": "4.2.1", "date": "2020-01-01T00:00:00.001Z",
         "description": "管理工具", "maintainers": [{"username": "包"}], "keywords": ["tool", "字"]},
    ]


def response(items=None, headers=None):
    hits = packages() if items is None else items
    body = {"total": len(hits), "objects": [{"package": p, "score": {"final": 0.9}} for p in hits]}
    return Reply(body, headers=headers or {"cache-control": "no-store"})


def cases():
    for cmd in ["search AB", "search ab test", "search cowboys boy", "search /test/", "search '字' '工具'",
                "search AB --searchlimit=3", "search AB --no-description", "search 'a b' '~%&c+*'",
                "search ab --registry={URL}custom/", "find ab", "s ab", "search _ --prefer-offline"]:
        for flags in ["", " --json", " --parseable", " --color=always"]:
            yield Case(cmd + flags), response()
    for opts in ["from=2&limit=1", "quality=0.4&maintenance=0.2&popularity=0.1", "sortBy=quality",
                 "sortBy=maintenance", "sortBy=popularity", "sortBy=optimal&quality=0.1",
                 "sortBy=other&popularity=low", "from=3&from=4", "from=a%2Bb&quality=a+b", "detailed=true"]:
        yield Case(f"search ABC '--searchopts={opts}' --json"), response()
    for expr in ["LIBNPMVERSION", "NLF", "nlf cowboys", "/version", "/version/", "/^test$/", "/^test/",
                 "/^@org/", "tool", "/[A-C]+/", "/@org|cli/", "/^a.*b$/", "/(boy|version)/", "/^ab$/",
                 "/jane/", "/[0-9]+/", "/^\\w+$/", "/\\bnlf\\b/", "/[/", "/(/", "/*/", "/a)/", "/x+/", "/^[a-z]{2,5}$/", "/a{2,}/"]:
        for flags in ["", " --json"]:
            yield Case(f"search ab '--searchexclude={expr}'" + flags), response()
    for body in [response([]), Reply({}), Reply({"objects": []}), response(headers={"cache-control": "max-age=90"}),
                 response(headers={"npm-notice": "Testing", "cache-control": "no-store"}),
                 response([dict(packages()[0], date="not-a-date")]), response([dict(packages()[0], date=1000)]),
                 response([{"name": "aa", "version": "1", "description": "\x1b[31mAa\x1b[0m\ncolor",
                            "maintainers": [{"username": "u\x1b[33mser\x1b[0m"}], "keywords": ["a\tb"]}])]:
        for flags in ["", " --json", " --parseable", " --color=always"]:
            yield Case("search Aa TEST" + flags), body
    for status in [400, 401, 403, 404, 500]:
        for flags in ["", " --json"]:
            yield Case("search Foo" + flags), Reply({"error": "unavailable"}, status)
    for args in ["search --json abc", "search abc --json --parseable", "search ab --silent"]:
        yield Case(args), response([{"name": "abc"}])


def local_cases():
    return [Case(args) for args in ["search", "search '' --json", "search --silent", "search a",
        "search A b --json", "search @org/name", "search a --workspace foo",
        "search '测试 包' 'b+&/~' --searchlimit=10", "search X --parseable --searchopts=sortBy=quality"]]



def check_patterns(npm, env, binary):
    from check_data import check_values
    import json
    samples = ["", "a", "b", "ab", "ba", "abc", "123", "abc000", "    ", "pkg.one+two", "字",
               "a/b", "a\nbc", "aab aabc", "foo @bar/name", "a"*32+"b", "admin@n.invalid"]
    expressions = ["a", "^a", "a$", "^a$", r"\ba", r"a\b", "[a-c]", "[^0-9]", "(a|b)+c", "字", ".",
                   r"\s+", r"\w+", r"^\d+$", r"\.", r"foo|@bar", r"^(@bar/)?name", "(?:ab)*", "[a-z]+",
                   "^$", ".*", "^(a|aa)*b$", "(a?)*b", "a{0}", "a{2}", "a{1,3}", "a{4,}", "(a|b){2,4}",
                   "a{1,2}?", "(ab|bc)?$", r"^a.*c$", "a+b", "a?b", "(a|b)*$", "a.*?b", "a{2000}",
                   "a**", "[", "(", ")", "/*", "+a", "[z-a]", "a{5,2}", "?"]
    values = [json.dumps([exp, text]) for exp in expressions for text in samples]
    check_values(npm, env, binary, "patterns", values, """
       console.log(JSON.stringify(inputs.map(s => {
         const [re, text] = JSON.parse(s)
         try {return new RegExp(re).test(text)} catch(e) {return e.message}
       })))
    """)
