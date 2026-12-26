"""Exact CLI fixtures and snapshots from test/lib/commands/{query,sbom}.js."""

import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot
from check_ls import files
from check_sbom import normalize
from reference import BIN, REVISION, SOURCE


def query_cases():
    # The mock's a and b have files named "name" and "version", not manifests.
    basic = {"name": "project", "dependencies": {"a": "^1.0.0", "b": "^1.0.0"},
             "peerDependencies": {"c": "1.0.0"}}
    data = files({"": basic})
    for name, version in [("a", "1.0.0"), ("b", "^2.0.0")]:
        data[f"project/node_modules/{name}/name"] = name
        data[f"project/node_modules/{name}/version"] = version
    yield "simple query", Case(["query", ":root, :root > *"], files=data)
    a = {"name": "a", "version": "1.0.0"}
    project = {"name": "project", "dependencies": {"a": "file:./a"}}
    yield "linked node", Case(["query", "[name=a]"], files=files({"": project, "a": a}),
                              links={"project/node_modules/a": "../a"})
    store = "node_modules/.store"
    linked = files({
        "": {"name": "project", "version": "1.0.0", "dependencies": {"nopt": "^7.0.0"}},
        f"{store}/nopt-hash/node_modules/nopt": {
            "name": "nopt", "version": "7.2.1", "dependencies": {"abbrev": "^2.0.0"}},
        f"{store}/abbrev-hash/node_modules/abbrev": {"name": "abbrev", "version": "2.0.0"},
    })
    links = {"project/node_modules/nopt": ".store/nopt-hash/node_modules/nopt",
             f"project/{store}/nopt-hash/node_modules/abbrev": "../../abbrev-hash/node_modules/abbrev"}
    for selector in [":root > *", ":root *"]:
        yield selector, Case(["query", selector], files=linked, links=links)
    lorem = {"name": "lorem", "version": "2.0.0"}
    yield "global", Case(["query", "[name=lorem]", "--global"],
                         files={"prefix/lib/node_modules/lorem/package.json": json.dumps(lorem)})
    root = {"name": "root", "workspaces": ["packages/*"]}
    ws = {"": root, "packages/a": a}
    lock = {"name": "root", "lockfileVersion": 3, "requires": True, "packages": {
        "": root, "node_modules/a": {"resolved": "packages/a", "link": True}, "packages/a": a}}
    args = ["query", "*", "--package-lock-only", "--workspace=a"]
    yield "package-lock-only with package lock and workspace", Case(
        args, files=files(ws) | {"project/package-lock.json": json.dumps(lock)})
    yield "no package lock and workspace", Case(args, files=files(ws))
    both = {"": root | {"version": "1.0.0"}, "packages/a": a, "packages/b": a | {"name": "b"}}
    yield "linked undeclared workspaces", Case(["query", ":root > *", "--install-strategy=linked"],
                                               files=files(both))


def sbom_cases():
    deps = {"foo": "^1.0.0", "bar": "^1.0.0", "chai": "^2.0.0"}
    data = {"": {"name": "test-npm-sbom", "version": "1.0.0", "dependencies": deps},
            "node_modules/chai": {"name": "chai", "version": "2.0.0"}}
    for name in ("foo", "bar"):
        data[f"node_modules/{name}"] = {"name": name, "version": "1.0.0", "dependencies": {"chai": "^1.0.0"}}
        data[f"node_modules/{name}/node_modules/chai"] = {"name": "chai", "version": "1.0.0"}
    for fmt in ("spdx", "cyclonedx"):
        yield f"sbom duplicate deps - {fmt}", Case(["sbom", f"--sbom-format={fmt}"], files=files(data))
    root = {"name": "test-npm-ls", "version": "1.0.0", "dependencies": {"foo": "^1.0.0", "chai": "^1.0.0"}}
    lock = {"dependencies": {"foo": {"version": "1.0.0", "requires": {"dog": "^1.0.0"}},
                             "dog": {"version": "1.0.0"}, "chai": {"version": "1.0.0"}}}
    yield "sbom lock file only", Case(["sbom", "--sbom-format=spdx", "--package-lock-only"],
                                      files=files({"": root}) | {"project/package-lock.json": json.dumps(lock)})


def snapshots(command):
    path = f"tap-snapshots/test/lib/commands/{command}.js.test.cjs"
    raw = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
         "cat-file", "blob", f"{REVISION}:{path}"],
        env={"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""})
    # Read the template literals as fixed data. None of the seven selected
    # snapshots use JS escapes. Keep the trailing newline emitted by the CLI.
    prefix = re.escape(f"exports[`test/lib/commands/{command}.js TAP ".encode())
    entries = re.findall(b"^" + prefix + rb"([^`\n]+) > [^`\n]+ 1`\] = `\n([^`]+)`$", raw, re.M)
    result = {name.decode(): text for name, text in entries}
    if len(result) != len(entries) or len(entries) != raw.count(b"exports["):
        raise AssertionError(f"unexpected {command} snapshot inventory")
    return result


def check_query(name, process, base, expected):
    rows = json.loads(process.stdout)
    if name == "no package lock and workspace":
        if (process.returncode != 1 or rows["error"]["code"] != "EUSAGE" or
                not process.stderr.startswith(b"npm error code EUSAGE\n")):
            raise AssertionError((name, process))
        return
    if process.returncode:
        raise AssertionError((name, process))
    if name == ":root > *":
        real = base / "project/node_modules/.store/nopt-hash/node_modules/nopt"
        if len(rows) != 1 or rows[0]["location"] != "node_modules/nopt" or rows[0]["realpath"] != str(real):
            raise AssertionError((name, rows))
    elif name == ":root *":
        locations = {row["name"]: row["location"] for row in rows}
        if len(rows) != 2 or locations != {"nopt": "node_modules/nopt",
                                           "abbrev": "node_modules/.store/abbrev-hash/node_modules/abbrev"}:
            raise AssertionError((name, rows))
    elif name == "linked undeclared workspaces":
        if [row["name"] for row in rows] != ["a", "b"]:
            raise AssertionError((name, rows))
    else:
        # mock-npm's local prefix maps to the project, its global prefix to
        # the CLI's POSIX prefix/lib. Only paths differ in these four snapshots.
        want = expected[name]
        for tag, path in [(b"{CWD}/prefix", base / "project"), (b"{CWD}/global", base / "prefix/lib")]:
            want = want.replace(tag, json.dumps(str(path), ensure_ascii=False).encode()[1:-1])
        if process.stdout != want:
            raise AssertionError((name, process.stdout, want))


def check_sbom(name, process, times, version, expected, ids):
    if process.returncode:
        raise AssertionError((name, process))
    normalized, uid = normalize(process.stdout, *times)
    if uid in ids:
        raise AssertionError((name, "repeated UUID", uid))
    ids.add(uid)
    # Match the exact cleanSnapshot of test/lib/commands/sbom.js, including
    # its fixed namespace even for test-npm-ls. Validate dynamic values first.
    doc = json.loads(process.stdout)
    fake = "12345678-90ab-cdef-1234-567890abcdef"
    stamp = "2020-01-01T00:00:00.000Z"
    if "SPDXID" in doc:
        namespace = "http://spdx.org/spdxdocs/" + doc["name"].replace("@", "-") + "-" + uid
        if (doc["documentNamespace"] != namespace or
                doc["creationInfo"]["creators"] != [f"Tool: npm/cli-{version}"]):
            raise AssertionError((name, doc))
        doc["documentNamespace"] = "http://spdx.org/spdxdocs/test-npm-sbom-1.0.0-" + fake
        doc["creationInfo"].update(created=stamp, creators=["Tool: npm/cli-10.0.0"])
    else:
        if doc["serialNumber"] != "urn:uuid:" + uid or doc["metadata"]["tools"][0]["version"] != version:
            raise AssertionError((name, doc))
        doc["serialNumber"] = "urn:uuid:" + fake
        doc["metadata"]["timestamp"] = stamp
        doc["metadata"]["tools"][0]["version"] = "10.0.0"
    cleaned = json.dumps(doc, indent=2, ensure_ascii=False).encode() + b"\n"
    if cleaned != expected[name]:
        raise AssertionError((name, cleaned, expected[name]))
    return normalized


def check_tree_commands(npm, binary, isolated_env):
    expected = {cmd: snapshots(cmd) for cmd in ("query", "sbom")}
    version = json.loads((npm / "package.json").read_bytes())["version"]
    raw = Path(tempfile.mkdtemp(prefix="tree-commands-", dir=BIN.parent))
    ids = set()
    samples = [*query_cases(), *sbom_cases()]
    for index, (name, case) in enumerate(samples):
        cmd = case.args[0]
        results = []
        with tempfile.TemporaryDirectory(prefix="tree-", dir=npm.parent) as tmp:
            base = Path(tmp) / "fixture"
            for label, exe in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                               ("vnpm", [binary])]:
                base.mkdir()
                cwd, env = fixture(case, base, isolated_env)
                env["UV_THREADPOOL_SIZE"] = "1"
                start = time.time_ns()
                p = subprocess.run([*exe, *case.args], cwd=cwd, env=env, capture_output=True, timeout=40)
                times = (start, time.time_ns())
                (raw / f"{index}-{label}.stdout").write_bytes(p.stdout)
                (raw / f"{index}-{label}.stderr").write_bytes(p.stderr)
                (raw / f"{index}-{label}.json").write_text(json.dumps({
                    "name": name, "args": case.args, "status": p.returncode, "start": start, "stop": times[1]}))
                if cmd == "query":
                    check_query(name, p, base, expected[cmd])
                    stdout = p.stdout
                else:
                    stdout = check_sbom(name, p, times, version, expected[cmd], ids)
                results.append((p.returncode, stdout, p.stderr, snapshot(base)))
                shutil.rmtree(base)
        if results[0] != results[1]:
            raise AssertionError((name, results, raw))
    if len(samples) != 11 or len(ids) != 6:
        raise AssertionError("incomplete query / SBOM command coverage")
    print("Tree commands: 8 query and 3 SBOM pairs match, including 7 pinned command snapshots.")
