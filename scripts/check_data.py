"""Cross-check the data types used by multiple npm commands."""

import json
import subprocess


def json_equal(a, b):
    """Keep JSON types distinct, including nested false/0 and true/1."""
    if type(a) is not type(b):
        return False
    if isinstance(a, dict):
        return a.keys() == b.keys() and all(json_equal(v, b[k]) for k, v in a.items())
    if isinstance(a, list):
        return len(a) == len(b) and all(json_equal(x, y) for x, y in zip(a, b, strict=True))
    return a == b


def check_values(npm, env, binary, mode, inputs, oracle, *, deny_tcp=False):
    from test_ports import guard
    source = json.dumps(inputs, ensure_ascii=False).encode()
    js = "const inputs = JSON.parse(require('fs').readFileSync(0,'utf8'))\n" + oracle
    expected, actual = [json.loads(subprocess.check_output(
        guard([],command) if deny_tcp else command, input=source, cwd=npm, env=env, timeout=40
    )) for command in (["node", "--no-global-search-paths", "-e", js], [binary, mode])]
    for case, want, got in zip(inputs, expected, actual, strict=True):
        if not json_equal(want, got):
            raise SystemExit(f"{mode} {case!r}: npm={want!r}, vnpm={got!r}")
    print(f"{mode}: {len(inputs)} data cases match.")


def interpolation_inputs():
    from itertools import product

    env = {"a":"${b}", "b":"value\\", "foo":"\\${a}?", "x y":"0", "π":"$&",
           "🚀":"yes", "变量":"", "x\ny":"newline", "x\tz":"tab", "question？":"?"}
    def case(s):
        return json.dumps({"input":s,"env":env}, ensure_ascii=False)
    for name, opt, count, suffix in product(
            [*env, "missing","", "?", "a?", "a$", "$b","a{", "a}","{a}","x?z","a${b}",
             "x\\", "x\\a", "a\rb","a.b", "a??","a?b", "a\u2028b"],
            ["","?"], [0,1,2,3,4,7,8,31,32,127,128], ["", "${b}", "${a?}${b}","}tail${a}"]):
        yield case("leading🚀" + "\\"*count + "${" + name + opt + "}" + suffix)
    for length in range(6):
        for chars in product("$\\{}?a", repeat=length):
            yield case("".join(chars))
    for text in ["${a}" * 1024, ("${missing?}" + "${b}${a}") * 320,
                 "${" * 2048 + "a}", "\\" * 16384 + "${a}", "${x" + "}"*8192, "${π}" + "🚀" * 4096]:
        yield case(text)


def check_interpolation(npm, env, binary):
    inputs = list(interpolation_inputs())
    check_values(npm,env,binary,"interpolation",inputs,r"""
      const expand = require("@npmcli/config/lib/env-replace.js")
      const answers = inputs.map(raw => {
        const { input, env } = JSON.parse(raw)
        const reads = []
        // An absent value is read once even for odd escape counts.
        const missing = new Proxy(Object.create(null), { get(_,key) { reads.push(key) } })
        return [expand(input,env), expand(input,missing), reads]
      })
      console.log(JSON.stringify(answers))
    """, deny_tcp=True)


def check_ascii_order(npm, env, binary):
    # Input contains printable ASCII only. Compare original indices to
    # observe stability even if two equal names have distinct payloads.
    alphabet = [chr(i) for i in range(32,127)]
    pairs = [x+y for x in alphabet for y in alphabet]
    inputs = ["\n".join([x,y,x,y]) for x in alphabet for y in alphabet]
    inputs += ["\n".join(row) for row in [
        ["", *alphabet, ""], pairs, pairs[::-1], [*pairs,*reversed(pairs)],
        ["@scope/"+x+"@1.0.0" for x in pairs],
        ["node_modules/"+x+"/lib" for x in pairs],
        ["", "z","a","A","a","a-","a_","a0","aa","aA","AA","Aa","a2","a10","A",""],
    ]]
    if len(inputs) != 9032:
        raise AssertionError("printable character combinations missing")
    check_values(npm,env,binary,"asciiOrder",inputs,r"""
      const compare = require("@isaacs/string-locale-compare")("en")
      const answers = inputs.map(s => {
        const names = s.split("\n")
        return names.map((_,i) => i).sort((i,j) => compare(names[i],names[j]))
      })
      console.log(JSON.stringify(answers))
    """,deny_tcp=True)


def check_json(npm, env, binary):
    cases = [
        "{}", "[]", '"escaped\\ntext"', '"\\uD83D\\uDE00"', '"你好"', '["",true,null,123]',
        '{"z":1,"a":2,"z":3}', '{"__proto__":1,"constructor":false,"toString":[null]}',
        '{"4294967295":1,"4294967294":2,"001":5,"2":6,"1":7,"-1":8,"a":9}',
        '[{"a":[1,2,3],"b":{}},[{"c": "nested"}]]', " -1.5 ", "-0", "10e2",
        "", "{", "}", "[,]", "true false", "nullz", '{"key":}', "[1,]", "01", "0.", "1e",
    ]
    cases.extend(json.dumps({str(n): chr(n), "a": ["a", "b", n]}) for n in range(128))
    # All BMP scalars and both extrema of every non-BMP high-surrogate
    # interval. Batch adjacent code units without crossing surrogate ranges.
    for lo, hi in [(0, 0xd800), (0xe000, 0x10000)]:
        for start in range(lo, hi, 256):
            text = "".join(chr(i) for i in range(start, start + 256))
            cases.extend((json.dumps(text), json.dumps(text, ensure_ascii=False)))
    for hi in range(0xd800, 0xdc00):
        for lo in (0xdc00, 0xddff, 0xdfff):
            token = f'"\\u{hi:04X}\\u{lo:04x}"'
            cases.extend([token, "{" + token + ":" + token + "}"])
    for sign in ("", "-", "+"):
        for whole in ("", "0", "01", "3", "104"):
            for frac in ("", ".", ".0", ".002", ".102400"):
                for power in ("", "e-9", "e-7", "e-6", "E4", "E+20", "e21", "e+50", "e", "e+", "e-"):
                    cases.append(sign + whole + frac + power)
    cases.extend(['"\\' + chr(n) + '"' for n in range(128) if chr(n) != "u"])
    cases.extend(['"\\u"', '"\\u0"', '"\\u01"', '"\\uFFF"', '"\\u03g0"',
                  '"\\u000g"', '"\\00"', '"\\x20"', '"unclosed', '"\\'])
    # Object.keys order and JSON.parse last-write semantics. Build the
    # input as text so Python cannot collapse duplicate properties first.
    from itertools import product
    names = ["0", "-0", "00", "01", "2", "11", "4294967294", "4294967295",
             "10000000000", "", "a", "A", "é", "e\u0301", "🍐", "2 "]
    keys = [json.dumps(name, ensure_ascii=False) for name in names]
    for a, b, c in product(keys, repeat=3):
        cases.append("{" + a + ":false," + b + ":[0]," + c + ":null}")
    cases.extend([r'{"a":"first","\u0061":"second","2":1,"\u0032":2}',
                  r'{"\u0030":"zero","0":[0],"𝕩":true,"\ud835\udd69":"last"}'])
    for size in (31, 32, 33, 257, 4096):
        fields = [f'"{i}":true,"k{i}":[],"{size-i}":false,"k{i}":null' for i in range(size)]
        cases.append("{" + ",".join(fields) + "}")
    check_values(npm, env, binary, "json", cases, """
      console.log(JSON.stringify(inputs.map(s => {
        try {
          const value = JSON.parse(s)
          return [JSON.stringify(value), JSON.stringify(value, null, 2)]
        } catch { return null }
      })))
    """)


def check_suggest(npm, env, binary):
    from itertools import product
    strings = ["", "🚀", "🦭", "😊", "a🚀", "编辑", "a" * 65]
    for n in range(1, 5):
        strings += ["".join(chars) for chars in product("ab", repeat=n)]
    pairs = [a + "\n" + b for a, b in product(strings, repeat=2)]
    check_values(npm, env, binary, "distance", pairs, r"""
      const {distance} = require("fastest-levenshtein")
      console.log(JSON.stringify(inputs.map(s => distance(...s.split("\n")))))
    """)
    commands = json.loads(subprocess.check_output(
        ["node", "--no-global-search-paths", "-e",
         "console.log(JSON.stringify(require('./lib/utils/cmd-list').commands))"],
        cwd=npm, env=env, timeout=30))
    inputs = commands + [s[:i] + s[i+1:] for s in commands for i in range(len(s))]
    check_values(npm, env, binary, "suggest", inputs, """
      const suggest = require("./lib/utils/did-you-mean.js")
      console.log(JSON.stringify(inputs.map(s => suggest(null, s))))
    """)


def check_query(npm, env, binary):
    # test/lib/utils/queryable.js: nested retrieval, query expansion, single
    # item unwrapping, bracket lovers, set arrays, delete and forbidden keys.
    data = {
        "name": "fixture", "version": "1.0.0", "empty": "", "nothing": None,
        "foo": {"bar": {"foo.bar": 2}, "1.0.0": {"key": 3}, "arr": [1, 2]},
        "list": [{"name": "first"}, {"name": "second", "other": 1}],
        "a": [[[{"b": [[{"c": "def"}]]}]]], "single": ["one"], "emptyArray": [],
        "[0]": "literal", "[iLoveBrackets]": True, "nums": [1, 2, 3],
        "scripts": {"test": "echo ok", "a.b": "echo ab"},
    }
    cases = []
    paths = [
        "name", "version", "missing", "missing[bar]", "foo[1.0.0].key", "foo.bar[foo.bar]",
        "name.x", "nothing.x", "list.name", "list[0]", "list.other", "list.0.name",
        "list[1].name", "list[3].name", "list[]", "list[].name", "list[0].arr[].name",
        "list[0].name.more", "foo.arr[0]", "foo.arr[]", "foo.arr.name", "foo.arr[4]",
        "missing.path", "missing[0]", "missing[0].x", "missing[].x", "missing[].x[]",
        "a[0][0][0].b[0][0].c", "single", "empty", "nothing", "emptyArray",
        "[0]", "[iLoveBrackets]", "scripts[a.b]", "scripts.test", "nums[1]", "nums[-1]",
        "nums[4]", "nums[01]", "nums[]", "nums.label", "foo[]", "foo.bar[]",
        "name[0]", "name.length", "list.length", "   name  ", "list[0].x.y", "foo.arr[][].v",
    ]
    for key in ["constructor", "__proto__", "prototype"]:
        paths.extend([key, f"{key}.scripts", f"foo.{key}.x", f"foo[{key}].x", f"items[].{key}"])
    for source in [data, {}, {"foo": [], "list": [1, 2], "nums": None}]:
        for key in paths:
            for unwrap in [True, False]:
                cases.append(dict(action="read", data=source, keys=[key], unwrap=unwrap))
            for force in [True, False]:
                cases.append(dict(action="set", data=source, key=key, value="new", force=force))
            cases.append(dict(action="delete", data=source, key=key))
    for keys in [["name", "foo.arr", "list.name", "name"], ["missing", "nothing", "single"]]:
        cases.append(dict(action="read", data=data, keys=keys))
    for value in [None, {}, [1, 2], True, 3]:
        cases.append(dict(action="set", data=data, key="list[].obj", value=value))
    for source in [None, True, "", 123]:
        cases.append(dict(action="read", data=source, keys=["missing"]))
    check_values(npm, env, binary, "query", [json.dumps(x) for x in cases], r"""
      const Queryable = require('./lib/utils/queryable.js')
      console.log(JSON.stringify(inputs.map(s => {
        const {action, data, key, keys, value, force, unwrap = false} = JSON.parse(s)
        try {
          const q = new Queryable(data)
          if (action === 'delete') q.delete(key)
          if (action === 'set') q.set(key, value, {force})
          const result = action === 'read' ? q.query(keys, {unwrapSingleItemArrays: unwrap}) : q.toJSON()
          return ['ok', JSON.stringify(result)]
        } catch (e) { return ['error', e.code || '', e.message] }
      })))
    """)


def check_json_errors(npm, env, binary):
    cases = ["", "  ", "{", "[", "[] x", "abc", "not json", "not valid json", "bad",
             "{x}", '{"a":', '{"a":1', '{"a" 2}', '{"a": [...', "[1,", "[1,]", "[true",
             "[1 2]", '{"x":1 "y":2}', '{"a":1,}', "undefined", "null x", "NaN", "01", "-",
             "1.", "1e-", '"unterminated', '"bad\\y"', '"bad\nx"', "{\n foo}",
             "wrong-value-really-long-sample", '{"a": "a long line of words", "b":nope}',
             "Infinity", "[object Object]", '"abc\\', '"\\u123x"', '{"entries":[{}, [],',
             '{"name":"非英语","x":}', '{"name":"🚀",\r\n  wrong}', "[0.23e+4;]"]
    for source in ['{"x":[1,2,true,null,"value",false]}', '{"a.b":{"x":{},"n":1.5e2}}']:
        cases.extend(source[:i] for i in range(len(source)))
    check_values(npm, env, binary, "jsonError", cases, r"""
      const enhanced = require('json-parse-even-better-errors')
      const err = (parse, s) => {
        try { parse(s) } catch (e) { return e.message }
        throw new Error('expected invalid input ' + JSON.stringify(s))
      }
      console.log(JSON.stringify(inputs.map(s => [err(JSON.parse, s), err(enhanced, s)])))
    """)


def check_inspect(npm, env, binary):
    # pkg get uses util.inspect at depth 5 for multiple results and String(value)
    # for single fields printed with workspace labels.
    values = [None, False, True, 0, -1, 1.25, "hello", "it's here", "it's \"quoted\"",
              "two ' quotes \" and `tick`", "中文", "🚀", "tabs\tand\nnewlines", [], {}, [None, [], {}],
              {"": "empty", "$a": 5, "1": True, "a.b": None, "@scope/pkg": "^1.0.0"},
              {"a": {"b": {"c": {"d": {"e": {"f": {"g": "z"}}}}}}},
              [{"name": "foo", "email": "one@test.example"}, {"name": "bar"}],
              ["aa", "bbb", "ccc", "d", "eeee", "f", "ggg", "hh", "ii"]]
    values += [chr(n) for n in range(160)]
    for n in range(1, 28):
        values.extend([list(range(n)), [str(i) for i in range(n)], {"foo": "a" * (50 + n), "x": 1}])
    check_values(npm, env, binary, "inspect", [json.dumps(x) for x in values], """
      const {inspect} = require('node:util')
      console.log(JSON.stringify(inputs.map(s => {
        const x = JSON.parse(s)
        const render = colors => inspect(x, {colors, depth: 5, maxArrayLength: null})
        return [render(false), render(true), String(x)]
      })))
    """)
