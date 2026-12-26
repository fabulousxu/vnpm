"""Raw SBOM comparisons for test/lib/commands/sbom.js and both format utilities."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import datetime
import difflib
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
import time
from uuid import UUID

from check_cli import Case, fixture, snapshot, worker_count
from check_ls import files, installed, more
from reference import BIN


@dataclass(frozen=True, kw_only=True)
class DocumentCase(Case):
    """Require successful generation and check these fields on both sides."""
    expected: str


def utility_cases(fmt):
    cmd = f"sbom --sbom-format={fmt}"
    root = {"name": "root", "version": "1.0.0"}
    mit = {"type": "MIT", "url": "http://opensource.org/licenses/mit-license.php"}
    apache = {"type": "Apache-2.0", "url": "http://opensource.org/licenses/apache2.0.php"}
    for licenses in ([mit], [mit, apache], ["MIT"]):
        yield DocumentCase(cmd, files=files({"": root | {"licenses": licenses}}),
                           expected="MIT OR Apache-2.0" if len(licenses) == 2 else "MIT")
    deps = {"dep1": "^0.0.1", "dep1-aliased": "npm:dep1@^0.0.1"}
    child = {"name": "dep1", "version": "0.0.1"}
    yield DocumentCase(cmd, files=files({"": root | {"dependencies": deps},
                                         "node_modules/dep1": child, "node_modules/dep1-aliased": child}),
                       expected="alias", env={"UV_THREADPOOL_SIZE": "1"})
    app = {"name": "app", "version": "1.0.0", "dependencies": {"root": "1.0.0"}}
    packages = {"": app, "node_modules/root": root | {"resolved": "https://github.com/foo/bar.git?a=b&c=d#1234"}}
    lock = json.dumps({"lockfileVersion": 3, "packages": packages})
    yield DocumentCase(cmd + " --package-lock-only", files=files({"": app}) | {"project/package-lock.json": lock},
                       expected="git")


def check_document(doc, expected):
    cdx = doc.get("bomFormat") == "CycloneDX"
    if expected == "alias":
        if cdx:
            actual = doc["dependencies"]
            wanted = [{"ref": "root@1.0.0", "dependsOn": ["dep1@0.0.1"]}, {"ref": "dep1@0.0.1", "dependsOn": []}]
        else:
            actual = doc["relationships"]
            root = "SPDXRef-Package-root-1.0.0"
            wanted = [{"spdxElementId": "SPDXRef-DOCUMENT", "relatedSpdxElement": root,
                       "relationshipType": "DESCRIBES"},
                      {"spdxElementId": "SPDXRef-Package-dep1-0.0.1", "relatedSpdxElement": root,
                       "relationshipType": "DEPENDENCY_OF"}]
    elif expected == "git":
        # Lockfile loading canonicalizes GitHub URLs before either formatter
        # sees them. check_sbom_tap.py separately exercises the original ?a=b&c=d#1234.
        actual = doc["components"][0]["purl"] if cdx else doc["packages"][1]["externalRefs"][0]["referenceLocator"]
        wanted = "pkg:npm/root@1.0.0?vcs_url=git%2Bhttps%3A%2F%2Fgithub.com%2Ffoo%2Fbar.git%231234"
    elif cdx:
        actual = doc["metadata"]["component"]["licenses"]
        wanted = [{"license": {"id": "MIT"}}] if expected == "MIT" else [{"expression": expected}]
    else:
        actual, wanted = doc["packages"][0]["licenseDeclared"], expected
    if actual != wanted:
        raise AssertionError((expected, actual, wanted))


def cases():
    root = {"name": "@org/app", "version": "1.2.3", "description": "Root application", "private": True,
            "author": {"name": "Ada"}, "license": "MIT", "homepage": "https://test.invalid/home",
            "repository": {"type": "git", "url": "git+https://test.invalid/repo.git"},
            "bugs": {"url": "https://test.invalid/issue"}}
    yield Case("sbom")
    yield Case("sbom --json")
    yield Case("sbom --sbom-format=other")
    yield Case("sbom --sbom-format=other --json")
    for fmt in ["cyclonedx", "spdx"]:
        cmd = f"sbom --sbom-format={fmt}"
        for data in [{}, {"name": "root"}, {"version": "1.0.0"}, root,
                     root | {"dependencies": {"missing": "^1", "not-installed": "~1.1"}},
                     root | {"optionalDependencies": {"not-installed": "1"}}]:
            yield Case(cmd, files=files({"": data}))
        for value in ["UNLICENSED", "GPL-2.0+", "MIT OR ISC", "(MIT)", "(ISC AND MIT) OR Apache-2.0",
                      "Apache-2.0 WITH LLVM-exception", {"type": "ISC"}, None, "not valid"]:
            pkg = root | {"license": value, "licenses": ["MIT", {"type": "BSD-2-Clause"}],
                          "author": "Ada <ada@example.invalid>", "repository": "some/project"}
            yield Case(cmd, files=files({"": pkg}))
        for flag in ["", "--omit=dev", "--omit=optional", "--omit=peer", "--omit=dev --omit=optional",
                     "--omit=dev --include=dev", "--sbom-type=application", "--sbom-type=framework",
                     "--sbom-type=bad", "--json", "--silent"]:
            yield Case(f"{cmd} {flag}", files=files(installed()), env={"UV_THREADPOOL_SIZE": "1"})
        for children in [{"a": "^2", "z": "*"}, {"a": "^1", "missing": "1"}, {"a": "2"}, {"a": "*"}, {}]:
            data = {"": root | {"dependencies": children, "bundleDependencies": ["a"]},
                    "node_modules/a": {"name": "a", "version": "1.0.1", "dependencies": {"b": "1"}},
                    "node_modules/a/node_modules/b": {"name": "b", "version": "1.3.0", "license": "ISC"},
                    "node_modules/b": {"name": "b", "version": "1.3.0"},
                    "node_modules/@x/c": {"name": "@x/c", "version": "2.1.0"}}
            for flag in ["", "--json"]:
                yield Case(f"{cmd} {flag}", files=files(data))
        ws = next(more())
        for flag in ["", "--no-workspaces", "-w b", "-w @org/c", "-w missing", "--workspaces",
                     "-w b -w @org/c", "--omit=dev", "-w b --include-workspace-root"]:
            yield Case(f"{cmd} {flag}", files=ws.files, links=ws.links, env={"UV_THREADPOOL_SIZE": "1"})
        yield Case(cmd, files=ws.files, links=ws.links, cwd="project/lib/b", env={"UV_THREADPOOL_SIZE": "1"})
        for data in [None, "{", '{"lockfileVersion":9}', json.dumps({"lockfileVersion": 3, "packages": {
            "": root | {"dependencies": {"a": "1", "b": "2"}},
            "node_modules/a": {"version": "1.0.0", "integrity": "sha256-QUJDZGU=",
                               "resolved": "https://test.invalid/a-1.0.0.tgz", "license": "MIT"},
            "node_modules/b": {"version": "2.0.0", "integrity": "sha1-AQID?source",
                               "resolved": "git+https://test.invalid/b.git#main"},
            "node_modules/c": {"version": "1.0.0", "integrity": "sha512-test", "extraneous": True},
        }})]:
            yield Case(cmd + " --package-lock-only",
                       files={} if data is None else {"project/package-lock.json": data})
    for fmt in ("cyclonedx", "spdx"):
        yield from utility_cases(fmt)


def normalize(raw, start, stop):
    """Validate exactly two generated fields. Do not reserialize any part of the document."""
    data = json.loads(raw)
    if data.get("bomFormat") == "CycloneDX":
        uid = data["serialNumber"].removeprefix("urn:uuid:")
        stamp = data["metadata"]["timestamp"]
    else:
        uid = data["documentNamespace"][-36:]
        stamp = data["creationInfo"]["created"]
    if str(UUID(uid)) != uid or UUID(uid).version != 4:
        raise AssertionError(f"invalid UUID {uid}")
    if not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z", stamp):
        raise AssertionError(f"invalid timestamp {stamp}")
    ms = round(datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp() * 1000)
    if not start // 1000000 <= ms <= stop // 1000000:
        raise AssertionError(f"timestamp outside process lifetime: {start} {stamp} {stop}")
    if raw.count(uid.encode()) != 1 or raw.count(stamp.encode()) != 1:
        raise AssertionError("unexpected repeated dynamic value")
    return raw.replace(uid.encode(), b"<uuid>").replace(stamp.encode(), b"<timestamp>"), uid


def compare_sbom(item, npm, binary, isolated_env, raw_dir):
    index, case = item
    results = []
    ids = []
    with tempfile.TemporaryDirectory(prefix="sbom-", dir=npm.parent) as tmp:
        base = Path(tmp) / "fixture"
        for label, cmd in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                           ("vnpm", [binary])]:
            base.mkdir()
            cwd, env = fixture(case, base, isolated_env)
            start = time.time_ns()
            run = subprocess.run([*cmd, *shlex.split(case.args)], cwd=cwd, env=env, capture_output=True, timeout=40)
            stop = time.time_ns()
            (raw_dir / f"{index}-{label}.stdout").write_bytes(run.stdout)
            (raw_dir / f"{index}-{label}.stderr").write_bytes(run.stderr)
            stdout = run.stdout
            if isinstance(case, DocumentCase):
                if run.returncode:
                    raise AssertionError((index, label, run.returncode, run.stderr, raw_dir))
                check_document(json.loads(stdout), case.expected)
            if run.returncode == 0:
                stdout, uid = normalize(stdout, start, stop)
                ids.append(uid)
            results.append((run.returncode, stdout, run.stderr, snapshot(base)))
            shutil.rmtree(base)
    a, b = results
    if a != b:
        diff = [f"{index}: {case.args}"]
        for left, right in zip(a, b, strict=True):
            if left == right:
                continue
            if isinstance(left, bytes):
                diff.extend(difflib.unified_diff(left.decode().splitlines(True), right.decode().splitlines(True), n=1))
            else:
                diff.append(f"{left} != {right}")
        raise AssertionError("\n".join(diff) + f"\nRaw output at {raw_dir}")
    return ids


def check_sbom(npm, binary, isolated_env):
    samples = list(cases())
    raw_dir = BIN.parent / "sbom-raw"
    raw_dir.mkdir(exist_ok=True)
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        batches = pool.map(lambda x: compare_sbom(x, npm, binary, isolated_env, raw_dir), enumerate(samples))
        ids = [uid for batch in batches for uid in batch]
    if not ids or len(ids) != len(set(ids)):
        raise AssertionError("missing or reused SBOM UUIDs")
    print(f"SBOM: {len(samples)} CLI cases match ({len(ids)//2} documents, UUID and time validated).")
