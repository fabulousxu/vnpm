"""Root lifecycle and composite commands. See test/lib/commands/{install,
ci,install-test,install-ci-test}.js and @npmcli/run-script/lib/run-script-pkg.js.
Only fixture-authored programs run. All TCP connections are denied.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from check_ls import files
from check_reify import pair

EVENTS = ["preinstall", "install", "postinstall", "prepublish", "preprepare",
          "prepare", "postprepare", "pretest", "test", "posttest"]
TRACE = 'echo "$npm_command:$npm_lifecycle_event:$npm_package_name" >> trace'
META = ('echo "$npm_command|$npm_lifecycle_event|$npm_package_name|$npm_package_version|'
        '$npm_package_config_f|$INIT_CWD|$PWD|$npm_package_json|$NODE_ENV|$COLOR" >> meta')
DIRTY = {"project/node_modules/.package-lock.json": "{}",
         "project/node_modules/old/temp": "unchanged", "project/node_modules/.cache/key": "old"}


def root(cmd, *, scripts=None, locked=True, fail="", extra=None, env=None, text=False, **kwargs):
    if scripts is None:
        scripts = {event: TRACE + ("; exit 7" if event == fail else "") for event in EVENTS}
    basic = {"name": "app", "version": "1.2.3"}
    app = {**basic, "scripts": scripts, "config": {"f": "42"}, **kwargs}
    data = files({"": app})
    if locked:
        data["project/package-lock.json"] = json.dumps({
            **basic, "lockfileVersion": 3, "requires": True, "packages": {"": basic}})
    data.update(extra or {})
    return Case(cmd + " --no-audit" + ("" if text else " --json"), files=data,
                env={"UV_THREADPOOL_SIZE": "1", **(env or {})})


def cases():
    commands = ["install", "ci", "it", "cit"]
    for cmd, flags in product(commands, [
            "", "--ignore-scripts", "--silent", "--loglevel=warn", "--no-save",
            "--dry-run", "--package-lock-only", "--dry-run --ignore-scripts", "--omit=dev",
            "--foreground-scripts", "--no-foreground-scripts", "--script-shell=/bin/sh",
            "--strict-allow-scripts", "--dangerously-allow-all-scripts",
            "--allow-scripts=p", "--color=always", "--install-strategy=linked",
            "--install-strategy=nested", "--install-strategy=shallow"]):
        yield root(cmd+" "+flags, extra=DIRTY)
    for cmd, event in product(commands, EVENTS):
        yield root(cmd, fail=event, extra=DIRTY)
    for cmd in commands:
        for flags in ["", "--ignore-scripts", "--omit dev", "--color always", "--script-shell=/bin/sh"]:
            yield root(cmd+" "+flags, scripts={k: META for k in EVENTS})
        for flags in ["", "--silent", "--dry-run", "--if-present", "--ignore-scripts"]:
            yield root(cmd+" "+flags, scripts={})
        for scripts in [
                {"preinstall": "echo early", "install": "echo mid", "postprepare": "echo last",
                 "pretest": "echo first", "test": "echo second", "posttest": "echo third"},
                {"test": "echo attempt; exit 9"}, {"pretest": "exit 2", "test": "echo never"},
                {"pretest": "echo first", "test": "echo second", "posttest": "exit 8"},
                {"preinstall": 1, "install": False, "test": 42, "prepare": "echo still"},
                {"install": "echo ok; echo diag >&2; exit 4"}, {"preinstall": "kill -PIPE $$"},
                {"install": "kill -TERM $$"}, {"test": "kill -TERM $$"}, {"test": ""},
                {"preinstall": "test -e node_modules/old/temp && echo old > seen || echo clean > seen",
                 "install": "test -f node_modules/.package-lock.json && echo lock >> seen || echo none >> seen",
                 "test": "echo done >> seen"}]:
            yield root(cmd, scripts=scripts, extra=DIRTY)
        for flags in ["", "--dry-run", "--package-lock-only"]:
            pre = ('test -e node_modules/old/temp && echo old > seen || echo clean > seen; '
                   'echo marker > node_modules/.created')
            yield root(cmd+" "+flags, scripts={"preinstall": pre, "test": TRACE}, extra=DIRTY)
        yield root(cmd+" --script-shell=/nonexistent-vnpm-test", extra=DIRTY)
        yield root(cmd, locked=False, extra=DIRTY)
        yield root(cmd, extra={**DIRTY, "project/package-lock.json": "{"})
        yield root(cmd, extra={**DIRTY, "project/package.json": "{"})
        yield root(cmd, extra={**DIRTY, "project/package.json": '{"scripts":null}'})
        yield root(cmd, extra=DIRTY, text=True)
        yield root(cmd, extra=DIRTY, scripts={"test": "echo body", "prepare": "echo prep"}, text=True)
        yield root(cmd, extra=DIRTY, devEngines={"runtime": {"name": "other", "onFail": "warn"}})
        yield Case(cmd+" --no-audit --json", files=DIRTY)
        for invalid in [{}, {"project/package.json": "invalid\n"}, {"project/package.json": "{\n\nabc"}]:
            yield Case(cmd+" --no-audit --json --color=always", files={**DIRTY, **invalid})
        for flags in ["", "--ignore-scripts"]:
            yield root(cmd+" "+flags, scripts={"preinstall": "echo pre; exit 12", "test": "echo body"})
        fake = "node_modules/.bin/node-gyp"
        for kwargs in [{}, {"gypfile": False}, {"scripts": {"preinstall": TRACE}}, {"scripts": {"install": TRACE}}]:
            c = root(cmd, extra={fake: '#!/bin/sh\necho "$1:$npm_lifecycle_event" > gyp\n',
                                "project/binding.gyp": "{}"}, **{"scripts": {"test": TRACE}, **kwargs})
            yield Case(c.args, files=c.files, env=c.env, executable=(fake,))
    for cmd in ["i .", "i ./", "i ./a", "it ./a", "install-test", "install-ci-test", "it ./missing",
                "ci ./a", "cit ./a", "up", "rm a", "prune", "dedupe", "find-dupes"]:
        yield root(cmd, extra=files({"a": {"name": "a", "version": "1.0.0"}}))
    for cmd in ["install", "it"]:
        # preinstall generates a missing input. install rewrites the next
        # script, which must be read again before postinstall.
        before = "mkdir -p lib; echo '{\"name\":\"lib\",\"version\":\"1.0.0\"}' > lib/package.json"
        yield root(cmd, scripts={"preinstall": before, "install": "test -L node_modules/lib", "test": TRACE},
                   dependencies={"lib": "file:lib"})
        after = "echo '{\"name\":\"new\",\"scripts\":{\"postinstall\":\"echo next\",\"test\":\"echo final\"}}' > package.json"
        yield root(cmd, scripts={"install": after, "postinstall": "exit 77", "test": "exit 88"})
        yield root(cmd, scripts={"install": "echo invalid > package.json"})
        yield root(cmd+" --color=always", scripts={"install": "echo invalid > package.json"})
        yield root(cmd+" --color=always", scripts={"install": "rm package.json"})
        yield root(cmd+" --color=always", scripts={"install": "rm package.json; mkdir package.json"})
    for cmd, flag in product(["i", "it", "install-test"],
                             ["-w a", "--workspaces", "--workspaces --include-workspace-root"]):
        members = {key: {"name": key, "version": "1.0.0", "scripts": {"test": TRACE}} for key in ["a", "b"]}
        yield root(cmd+" "+flag, extra=files(members), workspaces=["a", "b"])


def check_strict_linked(npm, binary, isolated_env):
    # test/lib/commands/install.js "linked strict install runs root lifecycle scripts only once".
    script = 'printf "%s\\n" "$npm_lifecycle_event" >> events'
    events = ("preinstall", "install", "postinstall")
    app = {"name": "project", "version": "1.0.0", "scripts": dict.fromkeys(events, script)}
    data = files({"": app, "dep": {"name": "dep", "version": "1.0.0"}})
    for i, spec in enumerate(["", " ./dep"]):
        cmd = "install" + spec + " --strict-allow-scripts --install-strategy=linked --no-fund --no-audit"
        for mode in ["", " --json"]:
            case = Case(cmd + mode, files=data)
            a, b = pair(npm, binary, isolated_env, case, f"linked-strict-{i}")
            expected = None if spec else ("file", 0o644, b"preinstall\ninstall\npostinstall\n")
            if a != b or a[0] or a[3].get("project/events") != expected:
                raise AssertionError(("strict linked root lifecycle", case, a, b))
    print("Strict linked install: 4 CLI cases match, including exact root script order.")


def check_root_lifecycle(npm, binary, isolated_env):
    data = list(cases())

    def compare(item):
        i, case = item
        a, b = pair(npm, binary, isolated_env, case, f"root-scripts-{i}")
        if a != b:
            raise AssertionError((i, case, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(data)))
    print(f"Root installation lifecycle: {len(data)} CLI cases match (exit, streams, files, CI guards).")
    check_strict_linked(npm, binary, isolated_env)
