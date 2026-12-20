"""Drive one reply per prompt, retaining the entire byte stream and filesystem."""

from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import select
import shlex
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot, worker_count


def dialogue(argv, cwd, env, answers):
    output = bytearray()
    with subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
        try:
            for answer in answers:
                pending = bytearray()
                while not pending.endswith((b": ", b") ")):
                    if not select.select([proc.stdout], [], [], 15)[0]:
                        raise TimeoutError(f"waiting for prompt: {bytes(pending)!r}")
                    chunk = os.read(proc.stdout.fileno(), 65536)
                    if not chunk:
                        raise AssertionError(f"process ended before reply {answer!r}, got {pending!r}")
                    pending.extend(chunk)
                output.extend(pending)
                proc.stdin.write((answer + "\n").encode())
                proc.stdin.flush()
            tail, errors = proc.communicate(input=b"", timeout=20)
            return proc.returncode, bytes(output) + tail, errors
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()


def interactive_cases():
    # test/lib/commands/init.js 'classic interactive npm init', 'npm init cancel', 'npm init error'.
    cases = []
    defaults = [""] * 10
    for answer in ["", "y", "yes", "Y", "yes please", "n", "no", " NO", "cancel"]:
        cases.append((Case("init"), defaults + [answer]))
    for flags in ["--scope=@scope", "--init-license=MIT", "--init-type=module",
                  "--init-private", "--no-init-private", "--json", "--silent",
                  "--init-author-name=Someone --init-author-email=a@example.test"]:
        cases.append((Case("init " + flags), defaults + [""]))
    custom = ["demo", "1.2.3", "An example", "app.js", "tap", "org/repo", "one, two three",
              "Developer <dev@example.test>", "MIT", "module"]
    cases.append((Case("init"), custom + ["y"]))
    cases.append((Case("init --init-private"), custom + ["no"]))
    cases.append((Case("init"), ["BAD NAME", "fs", "node_modules", "a", "bad", "v2.1.1"] +
                  defaults[2:8] + ["bad license", "LicenseRef-X", "MIT OR Apache-2.0", "", "y"]))
    for i in [0, 1, 2, 5, 9, 10]:
        cases.append((Case("init"), defaults[:i]))
    cases.append((Case("init", files={"project/package.json": "{"}), []))
    cases.append((Case("init", files={"project/package.json": '{"name":42}'}), []))
    cases.append((Case("init", files={"project/node_modules/mocha/x": "", "project/bin/one.js": "",
                                      "project/README.md": "# Header\n\nA description",
                                      "project/.git/config": '[remote "origin"]\n url = git@github.com:a/b'}),
                  defaults + ["yes"]))
    existing = {"z": 1, "name": "app", "version": "2.3.4", "main": "lib.js", "scripts": {},
                "repository": "u/r", "description": "hello", "keywords": [], "type": "module",
                "author": "Foo", "license": "Apache-2.0", "custom": True}
    for flags in ["", " --json"]:
        for answers in [[""] * 6, ["demo", "1.0.0", "New", "UNLICENSED", "module", "no"],
                        ["", "", "", "", "commonjs", "yes"]]:
            cases.append((Case("init" + flags, files={"project/package.json": json.dumps(existing)}),
                          answers))
    return cases


def compare_dialogue(case, replies, npm, binary, isolated_env):
    args = shlex.split(case.args) if isinstance(case.args, str) else case.args
    results = []
    with tempfile.TemporaryDirectory(prefix="dialogue-", dir=npm.parent) as tmp:
        path = Path(tmp) / "fixture"
        for program in (["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]):
            path.mkdir()
            cwd, env = fixture(case, path, isolated_env)
            results.append((*dialogue([*program, *args], cwd, env, replies), snapshot(path)))
            shutil.rmtree(path)
    expected, actual = results
    if expected != actual:
        details = [f"{case} {replies}"]
        for label, want, got in zip(("exit", "stdout", "stderr", "files"), expected, actual, strict=True):
            if want != got:
                details.append(f"{label}: npm={want!r}, vnpm={got!r}")
        return "\n".join(details)


def check_prompt(npm, binary, isolated_env):
    cases = interactive_cases()
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        results = pool.map(lambda pair: compare_dialogue(*pair, npm, binary, isolated_env), cases)
        diffs = [d for d in results if d]
    if diffs:
        raise SystemExit("\n".join(diffs))
    print(f"Interactive init: {len(cases)} CLI cases match (all prompts, exit, streams, files).")
