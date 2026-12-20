"""Cross-check the data types used by multiple npm commands."""

import json
import subprocess


def check_values(npm, env, binary, mode, inputs, oracle):
    source = json.dumps(inputs, ensure_ascii=False).encode()
    js = "const inputs = JSON.parse(require('fs').readFileSync(0,'utf8'))\n" + oracle
    expected, actual = [json.loads(subprocess.check_output(
        command, input=source, cwd=npm, env=env, timeout=40
    )) for command in (["node", "--no-global-search-paths", "-e", js], [binary, mode])]
    for case, want, got in zip(inputs, expected, actual, strict=True):
        if want != got:
            raise SystemExit(f"{mode} {case!r}: npm={want!r}, vnpm={got!r}")
    print(f"{mode}: {len(inputs)} data cases match.")


def check_json(npm, env, binary):
    cases = [
        "{}", "[]", '"escaped\\ntext"', '"\\uD83D\\uDE00"', '"你好"', '["",true,null,123]',
        '{"z":1,"a":2,"z":3}', '{"__proto__":1,"constructor":false,"toString":[null]}',
        '{"4294967295":1,"4294967294":2,"001":5,"2":6,"1":7,"-1":8,"a":9}',
        '[{"a":[1,2,3],"b":{}},[{"c": "nested"}]]', " -1.5 ", "-0", "10e2",
        "", "{", "}", "[,]", "true false", "nullz", '{"key":}', "[1,]", "01", "0.", "1e",
    ]
    cases.extend(json.dumps({str(n): chr(n), "a": ["a", "b", n]}) for n in range(128))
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
