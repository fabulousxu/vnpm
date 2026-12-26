"""Compare npm's pure allow-scripts-writer helpers with the installer policy writer."""

from hashlib import sha256
from itertools import product
import json
import re
import subprocess

from check_data import check_values
from reference import REVISION, ROOT, SOURCE


def writer_titles(env):
    path = "test/lib/utils/allow-scripts-writer.js"
    data = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
         "cat-file", "blob", f"{REVISION}:{path}"],
        env={**env, "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""}, timeout=20)
    titles = re.findall(r"^t\.test\('([^']+)',", data.decode(), re.M)
    # Hand-reviewed inputs below are positional. A source change, including
    # an assertion-only change, requires reviewing the corresponding group.
    if (sha256(data).hexdigest() != "be00c7ff2e7cae9cc7e132b54ea19696cbc34d036f87a6dafa1864cd20dad528"
            or len(titles) != 66 or len(set(titles)) != 66):
        raise AssertionError(f"review writer groups against {REVISION}:{path}")
    return titles


def package(name, version="1.0.0", resolved=None):
    leaf = name.rsplit("/", 1)[-1]
    url = resolved or f"https://registry.npmjs.org/{name}/-/{leaf}-{version}.tgz"
    return dict(name=name, packageName=name, version=version, resolved=url,
                location=f"node_modules/{name}", registry=True)


def write(nodes, existing=None, *, pin=True, deny=False, **opts):
    row = dict(action="deny" if deny else "approve", existing=existing or {},
               nodes=nodes if isinstance(nodes, list) else [nodes], **opts)
    if pin is not None and not deny:
        row["pin"] = pin
    return row


def writer_groups(npm):
    """Mirror the fixed test file in order. A group may make several calls."""
    def keys(*nodes):
        return dict(action="keys", nodes=nodes)

    canvas = package("canvas", "2.11.0")
    core = package("core-js", "3.0.0")
    lodash = [package("lodash", v) for v in ("4.17.21", "3.10.1")]
    repo = "git+ssh://git@github.com/foo/bar.git"
    git = package("bar", resolved=repo + "#deadbeefcafebabe1234567890abcdef12345678")
    local = package("local", resolved="file:../local")
    target = dict(name="local", packageName="local", version="1.0.0",
                  path=str(npm / "local"), realpath=str(npm / "local"))
    linked = dict(target, links=[dict(resolved="file:../local")])
    esbuild = dict(name="esbuild", packageName="esbuild", version="0.25.0", registry=True,
                   location="node_modules/esbuild", edges=[dict(name="esbuild", spec="^0.25.0")])
    mixed = [package("esbuild", "0.21.5"), esbuild]
    project = npm / "project"
    archive = dict(name="local", packageName="local", version="1.0.0",
                   resolved="file:" + str(project / "local.tgz"))
    no_version = dict(name="pkg", packageName="pkg", resolved="https://registry.npmjs.org/pkg/-/pkg-1.tgz")
    remote = "https://example.com/pkg.tgz"
    unknown = dict(name="", packageName="", resolved="git+ssh://no.parse")
    tar = dict(name="pkg", packageName="pkg", version="1.0.0")
    mirror = dict(resolved="https://private-mirror.example.com/blobs/abc123", registry=True)
    return [
        # 1–6. Keys, incoming file links, and single-version pins.
        [keys(canvas)], [keys(git)], [keys(local)],
        [keys(linked), write(linked), write(linked, {"file:local": False})],
        [keys(target), write(target)],
        [dict(action="single", nodes=[package("pkg")],
              keys=["pkg@1.2.3", "pkg", "pkg@^1", "pkg@1.2.3 || 2.0.0", "@@@bad"])],
        # 7–17. Initial approvals, stale pins, denials and multiple versions.
        [write(canvas)], [write(canvas, pin=False)],
        [write(canvas, {"canvas@2.10.0": True})],
        [write(canvas, {"canvas@2.10.0 || 2.11.0": True})],
        [write(canvas, {"canvas@2.11.0": True})],
        [write(canvas, {"canvas": False})],
        [write(canvas, {"canvas@2.11.0": False})],
        [write(canvas, {"canvas": True}, pin=False)],
        [write(canvas, {"canvas@2.10.0": True}, pin=False)],
        [write(lodash)], [write(lodash, {"lodash@4.17.21": True})],
        # 18–23. A missing resolved URL can leave only a trusted name.
        [keys(esbuild)], [write(esbuild)], [write(mixed)],
        [write(mixed, {"esbuild@0.21.5": True})],
        [write(esbuild, {"esbuild": True})], [write(esbuild, {"esbuild": False})],
        # 24–32. Denials, unrelated entries and non-registry sources.
        [write(core, deny=True)], [write(core, {"core-js@3.0.0": True}, deny=True)],
        [write(core, {"core-js": False}, deny=True)], [write(core, {"core-js": True}, deny=True)],
        [write(canvas, {"other": True, "unrelated@1.0.0": False})],
        [write(git)], [write(package("bar", resolved=repo + "#deadbeef"), pin=False)],
        [write(local)], [dict(action="roundtrip", base=str(project), nodes=[archive])],
        # 33–42. Empty groups, replacement, convergence and name conflicts.
        [write([], {"x": True})], [write(canvas, {"canvas": True})],
        [write(lodash, {"lodash": True})], [write(canvas, {"canvas": True}, pin=False)],
        [write(no_version, {"pkg": True})],
        [write(canvas, {"canvas": True, "canvas@2.10.0": True}, repeat=True)],
        [write(canvas, {"canvas": True, "canvas@2.11.0": False})],
        [write(canvas, {"@@@invalid": True})], [write([], {"existing": True}, deny=True)],
        [write(dict(name="", packageName=""), deny=True)],
        # 43–52. Path matching and identities for which no key is available.
        [write(local, {"file:../local": False})],
        [write(archive, {"file:local.tgz": False}, base=str(project))],
        [dict(action="targets", nodes=[dict(tar, resolved=remote)], existing={remote: False},
              keys=[remote, "https://example.com/other.tgz"])],
        [write(unknown, pin=False)], [write(no_version)], [write(no_version, {"pkg": True})],
        [write(dict(name="local", packageName="local", resolved="file:./local-dir"))],
        [keys(None)],
        [keys(dict(name="pkg", packageName="pkg", resolved="git+https://example.invalid/foo/bar.git#abc"))],
        [keys(dict(name="pkg", packageName="pkg", resolved="/abs/path/local"))],
        # 53–62. Hosted identities, aliases, tags, archives and default options.
        [write(package("bar", resolved=repo + "#abc"), {"github:other/other": True})],
        [write(package("foo"), {"foo@npm:bar@1.0.0": True})],
        [write(canvas, {"canvas@latest": True})],
        [write(dict(tar, resolved="file:pkg.tgz"), {"file:pkg.tgz": False})],
        [write(dict(tar, resolved=str(npm / "pkg.tgz")), {"./pkg.tgz": False})],
        [keys(dict(name="bar", resolved=repo))],
        [keys(dict(name="pkg", packageName="pkg", resolved="/abs/local-dir"))],
        [write(dict(name="bar", packageName="bar"), {"github:foo/bar": True}, pin=False)],
        [write(canvas, pin=None)], [write(unknown, {"github:foo/bar": False})],
        # 63–66. Warning text, multi-version retention and non-standard mirrors.
        [write(canvas, {"canvas": False}),
         write(package("canvas", "2.10.0"), {"canvas@2.10.0": False}),
         write(package("canvas", "2.10.0"), {"canvas@2.10.0 || 2.11.0": False})],
        [write(canvas, {"canvas@latest": False})],
        [write(package("canvas", "3.0.0"), {"canvas@1.0.0 || 2.0.0": True}, pin=False)],
        [keys(dict(mirror, path="/fake/mystery", name="mystery"), dict(mirror, name="mystery"), mirror)],
    ]


def repeated_edits():
    """Exercise both version orders and compare a second update of its own result."""
    # A scoped tarball URL repeating the scope in its basename is malformed.
    # Check it alone because the upstream writer requires one identity per group.
    malformed = package("@scope/example", resolved="https://registry.invalid/@scope/example/-/@scope/example-1.0.0.tgz")
    yield dict(action="keys", nodes=[malformed], test="scope repeated in archive name")
    yield write(malformed, repeat=True, test="no approval for malformed scoped archive")
    for name in ("example", "@scope/example"):
        a, b = (package(name, version) for version in ("1.0.0", "2.0.0"))
        missing = dict(name=name, packageName=name, registry=True, edges=[dict(name=name, spec="*")])
        one, two, stale = (f"{name}@{v}.0.0" for v in (1, 2, 3))
        policies = [{}, {name: True}, {name: False}, {one: True, stale: True, "other": False},
                    {one: True, two: False}, {stale: False, name: False}, {name: False, stale: False},
                    {one + " || 2.0.0": True, name: True}, {f"{name}@latest": False}]
        for nodes, existing, mode in product(
                ([a, b, a], [b, a, b], [a, missing], [missing, b]),
                policies, (dict(pin=True), dict(pin=False), dict(deny=True))):
            yield write(nodes, existing, **mode, repeat=True, test="repeated policy edit")


def check_approval_writer(npm, env, binary):
    titles = writer_titles(env)
    inputs = []
    for title, rows in zip(titles, writer_groups(npm), strict=True):
        if not rows:
            raise AssertionError(f"missing writer inputs for {title}")
        inputs.extend(json.dumps({"base": str(npm), "test": title, **row}) for row in rows)
    if len(inputs) != 71:
        raise AssertionError("incomplete writer probes")
    repeated = list(repeated_edits())
    if len(repeated) != 218:
        raise AssertionError("incomplete repeated writer cases")
    inputs.extend(json.dumps({"base": str(npm), **row}) for row in repeated)
    oracle = f"""
const compare = require({json.dumps(str(ROOT / "scripts/js/approval-writer.cjs"))})
const writer = require('./lib/utils/allow-scripts-writer.js')
const allowed = require('./workspaces/arborist/lib/script-allowed.js')
console.log(JSON.stringify(compare(inputs, writer, allowed)))
"""
    check_values(npm, env, binary, "approvalWriter", inputs, oracle, deny_tcp=True)

    # Replay the same input without CLI grouping. No trusted identity is
    # required to report an existing denial, even though no grant is added.
    direct = [dict(json.loads(row), writer=True) for row in inputs]
    url = "https://example.com/pkg.tgz"
    unknown = dict(name="pkg", packageName="pkg", version="1.0.0", resolved=url)
    for denial, pin, method in product((False, True), (False, True), ("approve", "deny")):
        existing = {url if denial else "https://example.com/other.tgz": False, "other": True}
        direct.append(write(unknown, existing, pin=pin, deny=method == "deny",
                            writer=True, repeat=True, base=str(npm)))
    check_values(npm, env, binary, "approvalWriter", [json.dumps(row) for row in direct],
                 oracle, deny_tcp=True)
