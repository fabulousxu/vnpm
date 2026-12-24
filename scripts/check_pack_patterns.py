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


def check_pack_patterns(npm, env, binary, isolated_env):
    cases = list(brace_cases())
    walker_cases(npm, env, cases)
    extra = [
        ({"files": ["d/{a..c}.txt"]}, {f"d/{n}": n for n in ["a.txt", "b.txt", "cc", "c.txt", "x.txt"]}),
        ({"files": ["file{1..3}"]}, {name: name for name in ["file1", "file02", "file3", "file2", "file4"]}),
    ]
    git_cases(npm, env, binary, isolated_env, "braces", extra + cases[::9])
    check_relative(npm, env, binary, isolated_env)
