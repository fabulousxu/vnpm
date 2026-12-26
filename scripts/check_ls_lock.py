"""Compare the pinned test/lib/commands/ls.js lock fixtures through the real CLI.

Numbers denote the one-based nested TAP index within that file. The same
number is used for the source mapping and for reporting a failed comparison.
"""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot, worker_count
from offline_pair import pair


ROOT = "project/package.json"
LOCK = "project/package-lock.json"
HIDDEN = "project/node_modules/.package-lock.json"
GIT = "git+https://github.com/isaacs/abbrev-js.git"
COMMIT = "b8f3a2fc0c3bb8ffd8b0d0072cc6b5a3667e963c"
PATCH = "patches/foo@1.0.0.patch"
VIRTUAL = "ls --package-lock-only --json"
ALIAS_URL = "https://localhost:8080/abbrev/-/abbrev-1.1.1.tgz"
SIMPLE_URL = "https://registry.npmjs.org/simple-output/-/simple-output-2.1.1.tgz"
INTEGRITY = {
    "1.0.1": "sha512-8AN9lNCcBt5Xeje7fMEEpp5K3rgcAzIpTtAjYb/YMUYu8SbIVF6wz0WqACDVKvpQOUcSfNHZQNLNmue0QSwXOQ==",
    "1.0.0": "sha512-3nmvzIb8QL8OXODzipwoV3U8h9OQD9g9RwOPuSBQqjqSg9JZR1CCFOWNsDUtOfmwY8HFUJV9EAZ124uhqVxq+w==",
    "2.0.0": "sha512-KTYkpRv9EzlmCg4Gsm/jpclWmRYFCXow8GZKJXjK08sIZBlElTZEa5Bw/UQxIvEfcKmWXczSqItD49Kr8Ax4UA==",
}


def project(dependencies, **extra):
    return dict(name="test-npm-ls", version="1.0.0", dependencies=dependencies, **extra)


def legacy():
    # ls --package-lock-only > ls --package-lock-only --json. The first
    # fixtures have neither lockfileVersion nor a packages table.
    common = {"foo": "^1.0.0", "chai": "^1.0.0"}
    lock = {"foo": dict(version="1.0.0", requires={"dog": "^1.0.0"}),
            "dog": dict(version="1.0.0"), "chai": dict(version="1.0.0")}
    extra = dict(lock, ipsum=dict(version="1.0.0"))
    for i, roots, entries, options in (
        (128, common, lock, "--all"),
        (129, {"foo": "^1.0.0"}, lock, "--all"),
        (130, {name: "^1.0.0" for name in extra}, extra, "--all --long"),
        (131, common, extra, "--all chai"),
        (132, common, extra, "--all dog"),
        (133, dict(common, ipsum="^1.0.0"), extra, "--all dog@* chai@1.0.0"),
        (134, common, lock, "--all notadep"),
        (135, common, lock, ""),
        (136, common, lock, "--depth=0"),
        (137, common, lock, "--depth=1"),
        (138, {"foo": "^2.0.0", "ipsum": "^1.0.0"}, lock, "--all"),
        (140, {"a": "npm:b@1.0.0"}, {"a": dict(version="npm:b@1.0.0",
                resolved="https://localhost:8080/abbrev/-/abbrev-1.0.0.tgz")}, "--all"),
    ):
        yield i, Case(f"{VIRTUAL} {options}".rstrip(), files={
            ROOT: json.dumps(project(roots)), LOCK: json.dumps(dict(dependencies=entries))})
    git = {"version": f"git+ssh://git@github.com/isaacs/abbrev-js.git#{COMMIT}", "from": "abbrev@" + GIT}
    yield 141, Case(VIRTUAL + " --all", files={
        ROOT: json.dumps(project({"abbrev": GIT})),
        LOCK: json.dumps(project({"abbrev": git}, lockfileVersion=2, requires=True))})


def scoped():
    # Both "from lockfile" tests share the v2 lock, but #112 has no
    # manifest for the nested copy. Preserve its two ordinary files.
    a, b = "@isaacs/dedupe-tests-a", "@isaacs/dedupe-tests-b"
    root = dict(name="dedupe-lockfile", version="1.0.0", dependencies={a: "1.0.1", b: "1||2"})

    def record(name, version):
        file = name.split("/")[-1] + "-" + version + ".tgz"
        return dict(version=version, resolved=f"https://registry.npmjs.org/{name}/-/{file}",
                    integrity=INTEGRITY[version])

    parent, child, top = record(a, "1.0.1"), record(b, "1.0.0"), record(b, "2.0.0")
    loc = "node_modules/" + a
    nested = loc + "/node_modules/" + b
    other = "node_modules/" + b
    packages = {"": root, loc: dict(parent, name=a, dependencies={b: "1"}),
                nested: dict(child, name=b), other: dict(top, name=b)}
    deps = {a: dict(parent, requires={b: "1"}, dependencies={b: child}), b: top}
    data = {ROOT: json.dumps(root), LOCK: json.dumps(dict(root, lockfileVersion=2, requires=True,
                                                         packages=packages, dependencies=deps))}
    yield 139, Case(VIRTUAL + " --all", files=data)
    yield 112, Case("ls --all --json", files=data | {
        f"project/{loc}/package.json": json.dumps(dict(name=a, version="1.0.1")),
        f"project/{other}/package.json": json.dumps(dict(name=b, version="2.0.0")),
        f"project/{nested}/name": b, f"project/{nested}/version": "1.0.0"})


def hidden():
    # Write the hidden lock last, after all package directories. The npm
    # test uses touchHiddenPackageLock for the same freshness condition.
    def sample(cmd, name, spec, manifest, record):
        location = "node_modules/" + name
        return Case(cmd, files={ROOT: json.dumps(project({name: spec})),
                                f"project/{location}/package.json": json.dumps(manifest),
                                HIDDEN: json.dumps({"packages": {location: record}})})

    alias = dict(name="b", version="1.0.0")
    target = dict(alias, _from="a@npm:b", _resolved=ALIAS_URL, _requested={"type": "alias"})
    locked = dict(alias, resolved=ALIAS_URL)
    full = locked | {"from": target["_from"], "requested": target["_requested"]}
    yield 41, sample("ls --all", "a", "npm:b@1.0.0", target, full)
    yield 87, sample("ls --all --parseable", "a", "npm:b@1.0.0", target, locked)
    yield 120, sample("ls --all --json", "a", "npm:b@1.0.0", alias, full)

    # These Git and registry strings are display data only. No fetching.
    abbrev = dict(name="abbrev", version="1.1.1")
    raw = GIT.replace("://", ":")
    git = dict(abbrev, _id="abbrev@1.1.1", _from=GIT, _resolved=f"{GIT}#{COMMIT}",
               _requested=dict(type="git", raw=raw, rawSpec=raw, saveSpec=GIT,
                               fetchSpec=GIT.removeprefix("git+"), gitCommittish=None))
    locked = dict(abbrev, resolved=git["_resolved"])
    full = locked | {"from": GIT}
    yield 42, sample("ls --all", "abbrev", GIT, git, full)
    yield 88, sample("ls --all --parseable", "abbrev", GIT, git, locked)
    yield 121, sample("ls --all --json", "abbrev", GIT, git, dict(full, id=git["_id"]))

    name = "simple-output"
    simple = dict(name=name, version="2.1.1")
    requested = dict(type="tag", registry=True, raw=name, name=name, escapedName=name,
                     rawSpec="", saveSpec=None, fetchSpec="latest")
    package = dict(simple, _from=name, _id=name+"@2.1.1", _resolved=SIMPLE_URL, _requested=requested,
                   _requiredBy=["#USER", "/"], _shasum="3c07708ec9ef3e3c985cf0ddd67df09ab8ec2abc", _spec=name)
    locked = dict(simple, resolved=SIMPLE_URL, shasum=package["_shasum"])
    yield 44, sample("ls --all", name, "^2.0.0", package, locked)
    yield 89, sample("ls --all --parseable", name, "^2.0.0", package, locked)
    yield 122, sample("ls --all --json", name, "^2.0.0", package, package)

    root = project({"foo": "^1.0.0"})
    foo = dict(version="1.0.0", resolved="https://registry.npmjs.org/foo/-/foo-1.0.0.tgz",
               integrity="sha512-deadbeef", patched=dict(path=PATCH, integrity="sha512-abc"))
    patch = dict(name=root["name"], version=root["version"], lockfileVersion=4, requires=True,
                 packages={"": root, "node_modules/foo": foo})
    data = {ROOT: json.dumps(dict(root, patchedDependencies={"foo@1.0.0": PATCH})),
            "project/node_modules/foo/package.json": json.dumps(dict(name="foo", version="1.0.0")),
            HIDDEN: json.dumps(patch)}
    yield 149, Case("ls --all", files=data)
    yield 150, Case("ls --all --json", files=data)


def lock_cases():
    yield from legacy()
    yield from scoped()
    yield from hidden()
    # "broken resolved field" uses a regular v2 lock, not a hidden one.
    name = "npm-broken-resolved-field-test"
    installed = dict(name="a", version="1.0.1")
    record = dict(version="1.0.1", resolved="foo@dog://" + COMMIT, integrity=INTEGRITY["1.0.1"])
    yield 43, Case("ls --all", files={
        ROOT: json.dumps(dict(name=name, version="1.0.0", dependencies={"a": "^1.0.1"})),
        "project/node_modules/a/package.json": json.dumps(installed),
        LOCK: json.dumps(dict(name=name, version="1.0.0", lockfileVersion=2, requires=True,
                              packages={"": installed}, dependencies={"a": record}))})


def check_output(i, code, out, err):
    # Preserve raw equality first. These extra checks also fail if the
    # reference stops observing a lock or the scenario no longer applies.
    if code != int(i in {134, 138}) or (bool(err) != (i == 138)):
        raise AssertionError((i, code, out, err))
    text = {41: "a@npm:b@1.0.0", 42: f"abbrev@1.1.1 ({GIT}#{COMMIT})", 43: "a@1.0.1",
            44: "simple-output@2.1.1", 149: f"foo@1.0.0 [patched: {PATCH}]"}
    if i in text:
        if not out.decode().rstrip().endswith(" " + text[i]):
            raise AssertionError((i, text[i], out))
        return
    paths = {87: "a", 88: "abbrev", 89: "simple-output"}
    if i in paths:
        root, child = out.decode().splitlines()
        if child != f"{root}/node_modules/{paths[i]}":
            raise AssertionError((i, out))
        return
    data = json.loads(out)
    deps = data.get("dependencies", {})
    if i in {112, 139}:
        name = "@isaacs/dedupe-tests-b"
        nested = deps["@isaacs/dedupe-tests-a"]["dependencies"][name]
        if (deps[name]["version"] != "2.0.0" or not nested["resolved"].endswith("dedupe-tests-b-1.0.0.tgz")
                or (i == 139 and (nested["version"] != "1.0.0" or "problems" in data))
                or (i == 112 and (not nested["extraneous"] or nested["problems"] != data["problems"]))):
            raise AssertionError((i, out))
    elif i == 138:
        if (not err.startswith(b"npm error code ELSPROBLEMS\n") or "chai" in deps
                or not deps["foo"]["invalid"] or not deps["ipsum"]["missing"]
                or data["error"]["summary"] != "\n".join(data["problems"])):
            raise AssertionError((i, out, err))
    elif i == 150:
        if deps["foo"]["patched"] != PATCH:
            raise AssertionError((i, out))
    elif 128 <= i <= 137:
        names = {129: {"foo"}, 130: {"foo", "dog", "chai", "ipsum"}, 131: {"chai"},
                 132: {"foo"}, 134: set()}.get(i, {"foo", "chai"})
        children = deps.get("foo", {}).get("dependencies", {})
        if (set(deps) != names or "problems" in data
                or ("dog" in children) != (i in {128, 129, 130, 132, 133, 137})):
            raise AssertionError((i, out))
    else:
        slot, url = {
            120: ("a", ALIAS_URL),
            121: ("abbrev", f"{GIT}#{COMMIT}"),
            122: ("simple-output", SIMPLE_URL),
            140: ("a", "https://localhost:8080/abbrev/-/abbrev-1.0.0.tgz"),
            141: ("abbrev", f"git+ssh://git@github.com/isaacs/abbrev-js.git#{COMMIT}"),
        }[i]
        if set(deps) != {slot} or deps[slot]["resolved"] != url:
            raise AssertionError((i, out))


def check_lock_listings(npm, binary, isolated_env):
    rows = list(lock_cases())
    expected = {41, 42, 43, 44, 87, 88, 89, 112, 120, 121, 122, *range(128, 142), 149, 150}
    if len(rows) != len(expected) or {i for i, _ in rows} != expected:
        raise AssertionError("missing or duplicate lock listing case")

    def compare(item):
        i, case = item
        with tempfile.TemporaryDirectory(dir=npm.parent) as directory:
            fixture(case, Path(directory), isolated_env)
            initial = snapshot(Path(directory))
        a, b = pair(npm, binary, isolated_env, case, i, stdin=subprocess.DEVNULL)
        if a != b or a[3] != initial:
            raise AssertionError(("test/lib/commands/ls.js", i, case.args, initial, a, b))
        check_output(i, *a[:3])

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, rows))
    print(f"Lock listings: {len(rows)} CLI pairs match without modifying the project or cache.")
