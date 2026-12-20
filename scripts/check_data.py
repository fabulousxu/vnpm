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
