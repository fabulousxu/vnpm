"""test/lib/commands/explain.js and fund.js path and selection regressions."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot
from check_explain import example
from check_fund import viewer_case
from check_ls import files
from reference import REVISION, SOURCE, check_temp_root, reference_command
from test_ports import guard

INVALID = " not a valid package name @1.2.3"


def fund_snapshots():
    path = "tap-snapshots/test/lib/commands/fund.js.test.cjs"
    raw = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
         "cat-file", "blob", f"{REVISION}:{path}"],
        env={"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""})
    result = {}
    for key, name in [
            ("versionless", "fund pkg missing version number"),
            ("typed", "fund a package with type and multiple sources"),
            ("name", "workspaces filter funding info by a specific workspace name"),
            ("path", "workspaces filter funding info by a specific workspace path")]:
        prefix = f"exports[`test/lib/commands/fund.js TAP {name} > ".encode()
        _, rest = raw.split(prefix)
        entry = rest.split(b"\n\n", 1)[0]
        # Fixed TAP data only. These four templates escape ASCII tree
        # branches and backticks around the suggested command.
        _, text = entry.rstrip(b"\n").split(b"] = `\n")
        if not text.endswith(b"`") or b"\\" in text.replace(b"\\`", b""):
            raise AssertionError((key, text))
        result[key] = text[:-1].replace(b"\\`", b"`")
        # archy already ends its tree with LF. The real output.standard
        # adds one more. The typed prompt is built by joining bare lines.
        if key != "typed":
            result[key] += b"\n"
    return result


def examples():
    yield "invalid", Case(["explain", INVALID])
    for label, mode in [("absolute", "--color=always"), ("absolute-json", "--json")]:
        yield label, Case(["explain", "{BASE}/project/node_modules/foo", mode],
                          files=files(example()), env={"UV_THREADPOOL_SIZE": "1"})

    root = {"name": "using-symlink-ref", "version": "1.0.0"}
    a = {"name": "a", "version": "1.0.0", "funding": "http://example.com/a"}
    yield "symlink", viewer_case(["fund", "./node_modules/a"], files({"": root, "a": a}),
                                 links={"project/node_modules/a": "../a"})
    root = {"name": "foo", "funding": "http://example.com/foo"}
    yield "versionless", viewer_case(["fund", "--no-unicode"], files({"": root}))
    typed = [{"type": "Foo", "url": root["funding"]}, {"type": "Lorem", "url": "http://example.com/foo-lorem"}]
    yield "typed", viewer_case(["fund", "."], files({"": {**root, "funding": typed}}))
    root = {"name": "workspaces-support", "version": "1.0.0",
            "workspaces": ["packages/*"], "dependencies": {"d": "^1.0.0"}}
    data = {"": root}
    links = {}
    for name, dep in [("a", "c"), ("b", "d")]:
        url = "https://example.com/a" if name == "a" else "http://example.com/b"
        data["packages/" + name] = {"name": name, "version": "1.0.0", "funding": url,
                                    "dependencies": {dep: "^1.0.0"}}
        links["project/node_modules/" + name] = "../packages/" + name
        sources = ["http://example.com/c", "http://example.com/c-other"] if dep == "c" else "http://example.com/d"
        data["node_modules/" + dep] = {"name": dep, "version": "1.0.0", "funding": sources}
    for key, selector in [("name", "a"), ("path", "./packages/a")]:
        yield key, viewer_case(["fund", "--no-unicode", "--workspace=" + selector], files(data), links=links)


def check_output(key, proc, tree, expected, index):
    code, out, err = proc.returncode, proc.stdout, proc.stderr
    if key == "invalid":
        ok = code == 1 and not out and b"npm error No dependencies found matching " + INVALID.encode() in err
    elif code or err:
        ok = False
    elif key == "absolute-json":
        [item] = json.loads(out)
        ok = (item["name"], item["version"], item["location"]) == ("foo", "1.2.3", "node_modules/foo")
    elif key == "absolute":
        ok = all(text in out for text in (b"\x1b[", b"foo", b"1.2.3", b"node_modules/foo", b"baz"))
    elif key == "symlink":
        ok = not out and tree["home/opened"][2] == b"open:http://example.com/a\n" * (index + 1)
    else:
        ok = out == expected[key] and "home/opened" not in tree
    if not ok:
        raise AssertionError((key, code, out, err, tree.get("home/opened"), expected.get(key)))


def check_tree_paths(npm, binary, isolated_env):
    expected = fund_snapshots()
    parent = check_temp_root(npm.parent)
    count = 0
    for key, case in examples():
        commands = [case.args]
        if key == "symlink":
            commands.append(["fund", "./a"])
        with tempfile.TemporaryDirectory(dir=parent) as tmp:
            root = Path(tmp) / "fixture"
            sides = []
            for cmd in [reference_command(npm, case.args), [binary]]:
                root.mkdir()
                cwd, env = fixture(case, root, isolated_env)
                results = []
                for index, words in enumerate(commands):
                    args = [word.replace("{BASE}", str(root)) for word in words]
                    proc = subprocess.run(guard([], [*cmd, *args]), cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                          timeout=40, capture_output=True)
                    tree = snapshot(root)
                    check_output(key, proc, tree, expected, index)
                    results.append((proc.returncode, proc.stdout, proc.stderr, tree))
                sides.append(results)
                shutil.rmtree(root)
            if sides[0] != sides[1]:
                raise AssertionError((key, sides))
            count += len(commands)
    if count != 9:
        raise AssertionError(("incomplete explain/funding comparisons", count))
    print(f"Explain paths and funding: {count} CLI pairs and four original snapshots match.")
