"""Directory and local Git selection against the pinned npm-packlist walker."""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import tempfile

from check_cli import worker_count
from check_data import check_values
from check_git_prepare import compare, run_pair, sample
from reference import BIN


def walker_cases(npm, env, cases):
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        inputs = []
        for i, (spec, files) in enumerate(cases):
            root = Path(temp) / str(i)
            root.mkdir()
            pkg = {"name": "sample", "version": "1.0.0", **spec}
            for name, value in {**files, "package.json": json.dumps(pkg)}.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(value)
            inputs.append(json.dumps({"dir": str(root), "pkg": pkg}))
        check_values(npm, env, BIN / "dataProbe", "packlist", inputs, """
          const Arborist = require('@npmcli/arborist')
          const packlist = require('npm-packlist')
          async function run () {
            const output = []
            for (const line of inputs) {
              const {dir} = JSON.parse(line)
              const tree = await new Arborist({path:dir,ignoreExtension:true,ignoreScripts:true}).loadActual()
              const warnings = []
              const capture = (level, ...args) => { if (level === 'warn') warnings.push(args) }
              process.on('log', capture)
              try {
                const files = await packlist(tree, {path:dir})
                output.push([files, warnings])
              } finally {
                process.off('log', capture)
              }
            }
            console.log(JSON.stringify(output))
          }
          run()
        """, deny_tcp=True)


def git_cases(npm, env, binary, isolated_env, key, cases):
    def commands():
        for spec, files in cases:
            for cmd in ["pack URL --json", "i URL --json --no-progress", "diff --diff=URL --diff=."]:
                yield sample(cmd + " --ignore-scripts", {}, extra=spec, files=files)

    def verify(item):
        i, data = item
        return compare(*run_pair(npm, env, binary, isolated_env, (f"{key}-{i}", data)))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = list(pool.map(verify, enumerate(commands())))
    print(f"Git {key}: {counts.count(0)} direct CLI matches, "
          f"{sum(n > 0 for n in counts)} full matches after upstream clone cleanup.")


def brace_cases():
    words = ["a", "b", "c", "d", "x", "z", "y", "A", "B", "C", "a,b", "x,y", "q", "literal"]
    words += [str(i) for i in range(-4, 12)] + [f"{i:02d}" for i in range(10)]
    names = {f"d/{word}.txt": word for word in words}
    names.update({f"{part}/{i}.js": str(i) for i in range(4) for part in "abc"})
    patterns = [
        "d/{a..c}.txt", "d/{c..a}.txt", "d/{a..z..3}.txt", "d/{C..A..-2}.txt",
        "d/{0..4}.txt", "d/{1..11..3}.txt", "d/{3..1}.txt", "d/{10..1..-2}.txt",
        "d/{-3..2}.txt", "d/{-03..04..2}.txt", "d/{01..11..3}.txt", "d/{08..00..2}.txt",
        "d/{a,{x..z}}.txt", "d/{{a..d},z}.txt", "d/{-2..-2}.txt", "d/{1..1}.txt",
        "d/{A,B,{x,y}}.txt", "d/{a..2}.txt", "d/{a,b,c}.txt", "d/{a,,z}.txt",
        "{a..c}/{1..3}.js", "{b,c}/{2..0}.js", "d/{a..c,b}.txt", "d/{a..c..x}.txt",
    ]
    for pattern in patterns:
        yield {"files": [pattern]}, names
        yield {"files": ["d", "a", "b", "c", "!" + pattern]}, names
        yield {}, {**names, ".npmignore": pattern + "\n"}
        yield {}, {**names, ".npmignore": "*\n!" + pattern + "\n"}


def relative_cases():
    files = {path: path for path in [
        "a", "config", "lib/A.js", "lib/B", "lib/src/main.js", "lib/src/old/b", "dir/sub/lib/file",
        "dir/.hidden", "empty/first", "file.a", "file.b", "foo.js", "bar.ts",
    ]}
    patterns = [
        "config/**", "lib/**", "lib/**/**", "**", "**/*", "a/**", "a/**/", "a/./**", "lib/./B",
        "lib/src/../B", "lib/../foo.js", "none/../a", "a/../config", "l*/../config", "*/../config",
        "lib/*/../B", "lib/../lib//B", "**/B", "lib/../**", "lib/src/../../foo.js", "lib/./../foo.js",
        "dir/**/../lib/B", "lib/src/old/../../../a", "lib/*/../../a", "lib/../dir/sub/../.hidden",
        "l*/**", "l*/src/./*.js", "{lib,none}/../config", "*/./../config", "lib/../a/**",
        "lib/src/old/..", "lib/../lib", "lib/..", "./lib/src/../B", "lib/A.js/**", "none*/../a",
        "lib/z*/../B", "lib/nope/../B", "lib/file*/../B", "lib/dir*/../**", "lib/**/../config",
        "dir/sub/**/../lib/B", "lib/**/../B", "lib/**/../A.js", "lib/**/../src/main.js",
        "lib/**/../main.js", "lib/**/..", "lib/*/..", "lib/*/../..", "a/./x", "a/../**",
        "lib/./**", "none*/../config/**", "lib/z*/../A.js", "lib/src/.././A.js", "{lib,no}/../A.js",
        "lib/**/./B", "lib/**/**/B", "file.*/**", "lib/*/**", "lib/A.js/**/**", "{a,b}/../foo.js",
        "lib/src/**/../B", "**/B/**", "**/main.js/**", "l*/B/**", "lib/*/main.js/**",
        "*/src/main.js/**", "lib/A.?s/**", "lib/[B]/**", "lib/A.js/.", "lib/.", "a/.", "**/.",
        "**/lib/**", "dir/**/../file", "dir/**/../sub/lib/file", "config//**", "config/**/**", "././a/**",
    ]
    for pattern in patterns:
        yield {"files": [pattern]}, files
        yield {"files": ["**", "!" + pattern]}, files


def check_relative(npm, env, binary, isolated_env):
    cases = list(relative_cases())
    walker_cases(npm, env, cases)
    extra = [
        ({"files": ["**", "!config/**", "!README.*"]},
         {n: n for n in ["conf/test", "config", "fig", "bin/data", "lib/log.txt", "data.json",
                          "README.md~", "README.md$", "README.mdt"]}),
        ({"files": ["lib/./sub", "lib/../lib/b"]}, {n: n for n in ["lib/sub/a", "lib/b", "lib/file.js"]}),
    ]
    git_cases(npm, env, binary, isolated_env, "relative", extra + cases[::13])


def extended_segments():
    from itertools import product
    choices = ["a|b","a|ab","a|bc|d","ab|b","[ab]|c","a?|b","a*|c","a|?b","a|*b","a|","|b",
               "@(a|b)|c","a|?(b|c)","*(a|b)|c","+(a|b)|c","!(a|b)|c","a|é|ß","🧡|a","[[:digit:]]|b"]
    rules = [f"{left}{op}({choice}){right}" for op,choice,(left,right) in
             product("@?*+!",choices,[("",""),("x","z"),("",".js"),("a","b"),("a",""),("","?"),("","*")])]
    rules += ["!(a)!(b)", "@(a|b)@(c|d)", "+(a|b)*(@(a|b)|c)", "*(!(x)|y)", "!(*.test).js",
              "!(a|b)*.js", "x!(a|b)*.js", "a*!(b)*.js", "@(a*|b[0-2]).js",
              "a!(b|c)??", "?()", "@()", "*()", "+()", "!()", "+(a|b", "a|b)", r"\+(a|b)",
              "*(+(a|b))", "*(@(a|b)|c)", "?(@(a|b)|c)", "@(@(@(a|b)|c)|d)", "!(b|+(a|c))",
              "+(a|@(b|c))", "*(|a)", "a@(b|*)", "!(ab|cd).txt", "+(file[12]|x).js", "@(a|*b)"]
    names = ["".join(cs) for n in range(1,5) for cs in product("abcd",repeat=n)]
    names += ["0","5","a2","209","xaz","xabz","xz","xcz","xabcz","xzz","ab.js","a.js","b.js",
              "aab.js","a2.js","b2.js","c.js","test.js","a.test.js","ab.txt","abc.txt","a.a",
              "file2file1.js","X","xy","x","y","z","*()","+()","@()","?()","!()","+(a|b",
              "a|b)","é","éa","ça","🧡","🧡a","🧡🧡",".a",".a.js","ßßß","ßaßb"]
    return rules,names


def extended_cases():
    words = ["a", "b", "c", "aa", "ab", "abc", "bc", "cd", "abab", "a1", "a0", "b3", "12", "ba", ".a"]
    names = {f"lib/{word}{ext}": word for word in words for ext in ["", ".js", ".test.js"]}
    names["other"] = "unchanged"
    for pattern in [
        "+(a|b)", "*(a|b)", "?(a|b)", "@(a|b)", "!(a|b)", "!(a|b)*",
        "!(a|b).js", "a!(a|b).js", "a!(b|c)??", "!(a)!(b)", "!(*.test).js", "a*!(b)*.js",
        "+(a|bc|d)", "@(a|b)@(a|b)", "+(a?|b)", "*(a|)", "@(|b)*", "a!(|b)",
        "a!(b|)", "*(a|b).js", "a+(?|b).js", "@(a|*b).js", "+([[:digit:]]|a)",
        "@(a|b[0-9])", "?([a-b]|12)", "@(a|b).@(js|ts)", "+(a|@(b|c))", "*(+(a|b))",
        "@(!(a|b)|c).js", "+(@(a|b)|c)", "*(@(a|b)|c)", "!(a|?(b|c))",
    ]:
        rule = "lib/" + pattern
        yield {"files": [rule]}, names
        yield {"files": ["lib", "!" + rule]}, names
        yield {}, {**names, ".npmignore": rule + "\n"}
        yield {}, {**names, ".npmignore": "*\n!" + rule + "\n"}


def check_extended(npm, env, binary, isolated_env):
    rules, names = extended_segments()
    inputs = ["\0".join([r, *names]) for r in rules]
    check_values(npm, env, BIN / "dataProbe", "packPatterns", inputs, """
      const {Minimatch} = require("minimatch")
      const options = {dot:true,nonegate:true,nocomment:true,optimizationLevel:2}
      console.log(JSON.stringify(inputs.map(line => {
        const [pattern,...names] = line.split("\\x00")
        const m = new Minimatch(pattern, options)
        return names.map(name => m.match(name))
      })))
    """, deny_tcp=True)
    cases = list(extended_cases())
    walker_cases(npm, env, cases)
    extra = [
        ({"files": ["lib/+(T|yes).js"]}, {n: n for n in ["x.js", "lib/T.js", "lib/.hidden.js",
                                                           "lib/yes.js", "lib/no.js"]}),
        ({"files": ["lib/@(A|B)"]}, {f"lib/{n}": n for n in "ABCZ"}),
        ({"files": ["lib/!(aa|bb)"]}, {f"lib/{n}": n for n in ["aa", "bb", "bc", "cc"]}),
        ({"files": ["lib/file?(a|b)"]}, {f"lib/{n}": n for n in ["filea", "fileb", "fileab", "file", "max"]}),
        ({"files": ["**/!(test)"]}, {n: n for n in [".test", "lib/file", "test/f", "dir/f", "test1", "lib/.test"]}),
    ]
    git_cases(npm, env, binary, isolated_env, "extglob", extra + cases[::11])


def locale_paths():
    yield ["ë.txt", "e.txt", "ím.txt", "ø.txt", "ss.txt", "ß.txt", "é.TXT", "É.txt", "z.txt"]
    yield ["a.txt", "⭐.txt", "👩‍💻.txt", "🧡.txt", "ⓐ.txt", "x.txt", "α.txt", "ω.txt", "🌱.txt"]
    yield ["你好", "您好", "测试", "工具", "🐱", "家", "あ", "ア", "ㄱ", "차", "🦊"]
    yield ["a.ö", "z.e", "b.É", "a.é", "c.中", "z.E", "d.🧡", "e.δ", "o"]
    yield ["İ.txt", "I.txt", "ı.txt", "i.txt", "i2.TXT", "I1.TXT", "i11.txt", "ı02.txt"]
    yield ["z/é.js", "z/É.js", "a/É.js", "B/É.js", "z/index.js", "Ω/index.js", "î/index.js"]
    yield ["a-10", "a-09", "a-1", "a-2", "a-01", "á-1", "á-10", "A-1", "É-3", "É-20"]
    yield ["a\nb", "a b", "a\tb", "a\rb", "a.b", "a;b", "ab", "a-b", "a_b", "a😃b"]
    yield ["@a/x", "x", "foo/x", ".dot/x", "💡/x", "@scope/x", "Z/x", "é/x"]
    yield [f"{v}-{n}.{ext}" for n in [2, 12, 1] for v in "aZçé☀💡π问" for ext in ["js", "É", "txt"]]


def local_path_cases():
    scenarios = [
        (["space name", " leading", "trailing ", "line\nbreak", "tab\tchar", "a\b.txt", "abc"], {}),
        (["a?b", "a!b", "a|b", '"quoted"', "a*b", "sub*/file", "br[ack]et", "@scope/q", "a&b"], {}),
        (["a.e", "a.É", "á.txt", "Z.txt", "ä.txt", "a.txt", "b.txt", "ß.txt", "ss.txt", "é.txt", "é.txt"], {}),
        (["z.txt", "中文.txt", "♥.txt", "🧡.txt", "🥝.txt", "A.txt", ".dot.txt", "👍.txt"], {}),
        (["你.txt", "李.txt", "好.txt", "我.txt", "第.txt", "中.txt", "国.txt", "文.txt", "汉.txt"], {}),
        (["data/f", "DATA/f", "lib/src/j.js", "lib/.hidden.js", "lib/empty.txt", "A.txt", "a.txt"], {}),
        (["conf/test", "config", "fig", "bin/data", "lib/log.txt", "data.json", "README.md~", "README.md$", "README.mdt"], {"files": ["**", "!config/**", "!README.*"]}),
        (["x.js", "lib/T.js", "lib/.hidden.js", "lib/yes.js", "lib/no.js"], {"files": ["lib/+(T|yes).js"]}),
        (["lib/A", "lib/B", "lib/C", "lib/Z"], {"files": ["lib/@(A|B)"]}),
        (["lib/aa", "lib/bb", "lib/bc", "lib/cc"], {"files": ["lib/!(aa|bb)"]}),
        (["lib/sub/a", "lib/b", "lib/file.js"], {"files": ["lib/./sub", "lib/../lib/b"]}),
        (["lib/filea", "lib/fileb", "lib/fileab", "lib/file", "lib/max"], {"files": ["lib/file?(a|b)"]}),
        ([".test", "lib/file", "test/f", "dir/f", "test1", "lib/.test"], {"files": ["**/!(test)"]}),
        (["d/a.txt", "d/b.txt", "d/cc", "d/c.txt", "d/x.txt"], {"files": ["d/{a..c}.txt"]}),
        (["lib/test/a", "lib/test/b", "lib/test/c"], {"files": ["/lib/test/a/", "!!lib/test/c"]}),
        (["file1", "file02", "file3", "file2", "file4"], {"files": ["file{1..3}"]}),
    ]
    for i,(names,spec) in enumerate(scenarios):
        files = {name: f"payload {i} {j}\n" for j,name in enumerate(names)}
        yield spec,files


def check_names(npm, env, binary, isolated_env):
    cases = list(local_path_cases())
    more = [({}, {path: f"file {i}\n" for i, path in enumerate(names)}) for names in locale_paths()]
    walker_cases(npm, env, cases + more)
    git_cases(npm, env, binary, isolated_env, "paths", cases + more)


def check_pack_patterns(npm, env, binary, isolated_env):
    cases = list(brace_cases())
    walker_cases(npm, env, cases)
    extra = [
        ({"files": ["d/{a..c}.txt"]}, {f"d/{n}": n for n in ["a.txt", "b.txt", "cc", "c.txt", "x.txt"]}),
        ({"files": ["file{1..3}"]}, {name: name for name in ["file1", "file02", "file3", "file2", "file4"]}),
    ]
    git_cases(npm, env, binary, isolated_env, "braces", extra + cases[::9])
    check_relative(npm, env, binary, isolated_env)
    check_extended(npm, env, binary, isolated_env)
    check_names(npm, env, binary, isolated_env)
