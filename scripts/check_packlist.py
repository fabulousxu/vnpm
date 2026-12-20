"""npm-packlist root walker on real temporary directories and Arborist nodes."""

import json
from pathlib import Path
import tempfile

from check_data import check_values


NAMES = """
README README.md readme.txt README~ readme.foo~ COPYING license LICENCE.MD License-old LICENSE.txt
foo a a.txt b.js setup.js .DS_Store .npmrc .hg/config .svn/data .git/config CVS/a .x.swp .lock-wscript
.wafpickle-1 archived-packages/data npm-debug.log x.orig ._bad .ignore @thing.txt @scope/name.json
.npm-extension.mjs .npm-extension.cjs package-lock.json npm-shrinkwrap.json yarn.lock pnpm-lock.yaml bun.lock bun.lockb
build/config.gypi build/other.js build/cache/config.gypi dist/a.js dist/index.js dist/index.css dist/a.js.map
lib/a.js lib/B.js lib/index.js lib/data.TXT lib/.private lib/.npmrc lib/.git/config lib/.DS_Store
lib/.x.swp lib/package-lock.json lib/foo.orig lib/npm-debug.log lib/.secret/x.js
lib/sub/helper.js lib/sub/a.ts lib/sub/a.b.js lib/sub/.hidden.js lib/sub/package.json
src/index.ts src/root.css src/a.js test/check.js test/assets/x bin/p bin/script.js bin/other
patches/a.patch patches/nested/b.patch patches/data.txt data/中文.txt data/no-ext data/.txt
""".split()


def scenarios():
    ignores = [
        {}, {".npmignore": ""}, {".gitignore": "lib/\nfoo\ntest\n"},
        {".gitignore": "src\na\n", ".npmignore": "test\nbin\n"},
        {".npmignore": "*.js\n!lib/a.js\n!lib/sub/**\n"},
        {".npmignore": "lib/*\n!lib/sub\nsrc/*.js\n*.txt\n"},
        {".npmignore": "lib\n!lib/sub/a.ts\n", "lib/.npmignore": "!a.js\n"},
        {".npmignore": "lib/\n!lib/a.js\n", "lib/.gitignore": "a.js\n!index.js\n"},
        {"lib/.npmignore": "sub/*.ts\n!*.orig\n", "lib/sub/.gitignore": "*.js\n"},
        {".npmignore": "**\n!*.css\n!lib/index.js\n"},
        {".npmignore": " # comment  \n\n*.js \r\n   !lib/index.js\r\n"},
        {".npmignore": "*.js\n!*.js\n!!*.js\n!b.js\n"},
        {".npmignore": "dist/\nlib\n", "lib/.npmignore": "!a.js\n", ".gitignore": "a\n"},
        {"lib/sub/.npmignore": "a.ts\n", "lib/sub/.gitignore": "helper.js\n"},
        {".npmignore": "readme*\npackage.json\nlicense*\ncopying\n"},
        {".npmignore": "/a\nlib/?[a-z].js\n**/test\n!test/assets/x\n"},
    ]
    specs = [
        {}, {"files": []}, {"files": ["lib"]}, {"files": ["./lib", "!lib/sub"]},
        {"files": ["dist/", "lib/a.js", "test", "!test/assets/", "src/root.css"]},
        {"files": ["*"]}, {"files": ["**/*.js", "!lib/**/*.js", "lib/index.js"]},
        {"files": ["{lib,src}/**/*.{js,ts}"]}, {"files": ["lib/*", "!lib/*.js", "lib/B.js"]},
        {"files": ["missing", "/src/", "./dist/**", "!!dist/*.map", "!/dist/index.js"]},
        {"files": ["./", "/", "!!", "", "notThere/"]}, {"files": ["**/*.txt", "foo", "@scope"]},
        {"files": ["lib/sub/**/*.js", "!lib/sub/a.*", "**/.hidden.js"]},
        {"files": [], "main": "lib/index.js", "bin": "./bin/p", "browser": "dist/index.js"},
        {"files": ["test"], "main": "./lib/index.js", "bin": {"p": "bin/script.js", "b": "bin/p"}},
        {"main": "lib/index.js", "bin": "./bin/p", "browser": "dist/index.js"},
        {"patchedDependencies": {"dep": "patches/a.patch", "other": "./patches/nested/b.patch"}},
        {"files": ["patches"], "patchedDependencies": {"dep": "patches/a.patch", "other": "./patches/nested/b.patch"}},
        {"files": ["patches/*.patch"], "patchedDependencies": {"dep": "patches/a.patch"}},
    ]
    for pkg in specs:
        for rule in ignores:
            yield pkg, rule, ""
    for pkg in specs:
        yield pkg, {"lib/.npmignore": "B.js\n"}, "lib/**/*.js\nsrc\npatches/**/*.txt\n"


def check_packlist(npm, env, binary):
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp)
        inputs = []
        for index, (spec, ignores, glob) in enumerate(scenarios()):
            folder = root / str(index)
            folder.mkdir()
            pkg = {"name": "sample", "version": "1.0.0", **spec}
            files = {name: "{}" for name in NAMES} | ignores | {"package.json": json.dumps(pkg)}
            for name, text in files.items():
                path = folder / name
                path.parent.mkdir(exist_ok=True, parents=True)
                path.write_text(text)
            (folder / "linked").symlink_to("lib")
            (folder / "link.js").symlink_to("lib/index.js")
            (folder / "dangling").symlink_to("missing")
            (folder / "invalid*name").write_text("skip")
            (folder / "empty").mkdir()
            (folder / "node_modules").mkdir()
            (folder / "node_modules/x").write_text("not bundled")
            inputs.append(json.dumps({"dir": str(folder), "pkg": pkg, "global": glob}))

        check_values(npm, env, binary, "packlist", inputs, """
          const Arborist = require('@npmcli/arborist')
          const packlist = require('npm-packlist')
          const run = async () => {
            const output = []
            for (const input of inputs) {
              const {dir, global} = JSON.parse(input)
              const tree = await new Arborist({path:dir,ignoreExtension:true,ignoreScripts:true}).loadActual()
              const warnings = []
              const capture = (level, ...args) => { if (level === 'warn') warnings.push(args) }
              process.on('log',capture)
              try {
                const files = await packlist(tree,{path:dir,globalIgnoreRules:global})
                output.push([files,warnings])
              } finally {
                process.off('log',capture)
              }
            }
            console.log(JSON.stringify(output))
          }
          run()
        """)
