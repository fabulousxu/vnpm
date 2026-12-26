"""bin/npx-cli.js and test/bin/npx-cli.js argument rewriting."""

from itertools import product
import json
import random
from check_data import check_values


# test/bin/npx-cli.js in TAP order. Keep the original argv and console.error
# calls as a second check on the oracle before comparing the Lean probe.
UPSTREAM_CASES = (
    (["foo"], ["exec", "--", "foo"], []),
    (["--", "foo"], ["exec", "--", "foo"], []),
    (["-x", "y", "foo", "-z"], ["exec", "-x", "y", "--", "foo", "-z"], []),
    (["--x=y", "--no-install", "foo", "-z"], ["exec", "--x=y", "--yes=false", "--", "foo", "-z"], []),
    (["-y", "--shell=bash", "-p", "foo", "-c", "asdf"],
     ["exec", "--yes", "--script-shell=bash", "--package", "foo", "--call", "asdf"], []),
    (["--npm", "/some/npm/bin", "--node-arg=--harmony", "-n", "--require=foobar",
      "--reg=http://localhost:12345/", "-p", "foo", "--always-spawn", "--shell-auto-fallback",
      "--ignore-existing", "-q", "foobar"],
     ["exec", "--registry", "http://localhost:12345/", "--package", "foo", "--loglevel", "warn",
      "--", "foobar"],
     [[f"npx: the --{key} argument has been removed."] for key in
      ("npm", "node-arg", "n", "always-spawn", "shell-auto-fallback", "ignore-existing")]
     + [["See `npm help exec` for more information"]]),
)


def input_lists():
    for args, _, _ in UPSTREAM_CASES:
        yield args
    flags = ["--no-install","-p","--package","--call","--script-shell","--shell","--userconfig",
             "--npm","-n","--node-arg","--shell-auto-fallback","--always-spawn","--ignore-existing",
             "--yes","--no","--color","--browser","--no-audit","--dry-run","--fund","--script-shell",
             "--unknown","--cache","--no-package-lock","--workspaces","--workspace","--loglevel","--help",
             "--legacy-peer-deps","--allow-scripts","--strict-allow-scripts","--dangerously-allow-all-scripts"]
    short = ["-enjoy-by","-d","-dd","-ddd","-quiet","-q","-s","-silent","-verbose","-desc","-help","-local",
             "-no","-porcelain","-readonly","-reg","-iwr","-ws","-a","-c","-f","-g","-L","-l","-m","-C","-S",
             "-B","-D","-E","-O","-P","-?","-H","-h","-v","-w","-y"]
    words = ["", "-", "--", "---", "--=x", "hello", "名", "a b", "a=b","-q=--v=tool","--package=p=a","---p","@s/p"]
    yield []
    for arg, suffix, tail in product(flags+short+words, ["", "=", "=1", "=--q", "=x=y"],
            [[], ["-p","p"], ["--","-n"], ["tool","--yes","-v"], ["a b","-q","arg","-p","y"]]):
        yield [arg+suffix,*tail]
    rng=random.Random(20261220)
    pool=flags+short+words
    for _ in range(2000):
        yield [rng.choice(pool)+rng.choice(["","","","=x","=-p","=--v=cmd"]) for _ in range(rng.randrange(1,15))]


def check_npx(npm, env, binary):
    # Stop the original launcher as soon as it calls npm's CLI. Its source
    # is loaded unmodified in a fresh CommonJS wrapper per input.
    inputs=[json.dumps(row,ensure_ascii=False) for row in input_lists()]
    upstream = "const upstream = " + json.dumps(UPSTREAM_CASES) + "\n"
    check_values(npm, env, binary, "npx", inputs, upstream + r"""
      const assert = require('node:assert/strict')
      const file = require.resolve('./bin/npx-cli.js')
      const cli = require.resolve('./lib/cli.js')
      const main = require.resolve('./bin/npm-cli.js')
      let result
      require.cache[cli] = { id: cli, filename: cli, loaded: true, exports: p => {
        if (result || p.argv[1] !== main) throw new Error('unexpected npm entry')
        result = p.argv.slice(2)
      } }
      const errors = console.error
      const argv = process.argv
      const answers = []
      assert.ok(inputs.length >= upstream.length)
      for (const input of inputs) {
        const args = JSON.parse(input)
        process.argv = [argv[0], file, ...args]
        let log = ''
        const calls = []
        console.error = (...words) => {
          calls.push(words)
          log += require('node:util').format(...words) + '\n'
        }
        result = null
        delete require.cache[file]
        require(file)
        if (!result) throw new Error('missing cli invocation')
        if (answers.length < upstream.length) {
          const [original, expected, warnings] = upstream[answers.length]
          assert.deepEqual(args, original)
          assert.deepEqual(process.argv, [argv[0], main, ...expected])
          assert.deepEqual(result, expected)
          assert.deepEqual(calls, warnings)
        }
        answers.push([result,log])
      }
      process.argv = argv
      console.error = errors
      console.log(JSON.stringify(answers))
    """)
