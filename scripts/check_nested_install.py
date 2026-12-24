"""Synthetic local installation on the graph in smoke-tests/test/large-install.js.

These fixtures are supplementary. Never write into the exported smoke harness or
use their results for either of its production-registry assertions.
"""

import base64
from collections import Counter
import hashlib
import json
from pathlib import PurePosixPath

from benchmark import large_install
from check_archive import package_bytes
from check_reify import install, pair


def make_blob(pkg, index):
    extra = {}
    for filename in pkg.get("bin", {}).values():
        part = PurePosixPath(filename)
        if not part.parts or ".." in part.parts or part.is_absolute():
            raise ValueError(filename)
        extra["package/" + str(part)] = f"offline fixture {index}\n"
    return package_bytes(pkg, extra=extra)


def archives():
    files, _ = large_install()
    lock = json.loads(files["project/package-lock.json"])
    slots = lock["packages"]
    by_url = {}
    for location, row in slots.items():
        if not location:
            continue
        # The same tarball can be a dev dependency in one place and a
        # production dependency in another. Aliases have an explicit name.
        name = row.get("name", location.rsplit("node_modules/", 1)[1])
        excluded = {"resolved", "integrity", "dev", "optional", "devOptional", "hasInstallScript"}
        pkg = {"name": name, **{k: v for k, v in row.items() if k not in excluded}}
        if "scripts" in pkg:
            raise AssertionError(("unexpected package scripts", location))
        index, previous = by_url.setdefault(row["resolved"], (len(by_url), pkg))
        if pkg != previous:
            raise AssertionError(("inconsistent metadata for archive", location))
        path = f"artifacts/{index:04d}.tgz"
        if "project/" + path not in files:
            files["project/" + path] = make_blob(pkg, index)
        data = files["project/" + path]
        row["resolved"] = "file:" + path
        row["integrity"] = "sha512-" + base64.b64encode(hashlib.sha512(data).digest()).decode()
    if len(by_url) != 1178:
        raise AssertionError(("unexpected archive count", len(by_url)))
    return files, lock


def nested_project():
    files, lock = archives()
    pkg = json.loads(files["project/package.json"])
    slots = lock["packages"]
    # The original tag needs a registry lookup. For this independent
    # file-only graph specify the locked version at both roots.
    for root in (pkg, slots[""]):
        if root["dependencies"]["@emotion/react"] != "11.10.":
            raise AssertionError("unexpected fixture tag")
        root["dependencies"]["@emotion/react"] = slots["node_modules/@emotion/react"]["version"]
    files["project/package.json"] = json.dumps(pkg, indent=2) + "\n"
    files["project/package-lock.json"] = json.dumps(lock, indent=2) + "\n"
    return files, slots


def warm_duplicates(files, slots):
    warmed = {}
    counts = Counter(r["resolved"] for k, r in slots.items() if k)
    for origin, count in counts.items():
        if count == 1:
            continue
        data = files["project/" + origin.removeprefix("file:")]
        digest = hashlib.sha512(data).hexdigest()
        warmed[f"cache/_cacache/content-v2/sha512/{digest[:2]}/{digest[2:4]}/{digest[4:]}"] = data
    if len(warmed) != 52:
        raise AssertionError(("unexpected shared archive count", len(warmed)))
    return {**files, **warmed}


def check_graph(label, slots, result, total, reuse):
    code, out, err, files = result
    if code or len(json.loads(out)["add"]) != total:
        raise AssertionError((label, code, out[:300], err[:300]))
    hidden = json.loads(files["project/node_modules/.package-lock.json"][2])["packages"]
    installed = {k[len("project/"):-len("/package.json")] for k in files
                 if k.startswith("project/node_modules/") and k.endswith("/package.json")}
    if set(hidden) != installed or len(installed) != total or not installed <= slots.keys():
        raise AssertionError((label, len(installed), len(hidden), total))
    expected = Counter()
    warnings = b""
    for location in installed:
        row = slots[location]
        name = row.get("name", location.rsplit("node_modules/", 1)[1])
        pkg = json.loads(files["project/" + location + "/package.json"][2])
        if pkg["name"] != name or pkg["version"] != row["version"] or hidden[location]["version"] != row["version"]:
            raise AssertionError((label, location, name, row["version"], pkg))
        expected[row["integrity"]] += 1
        if "deprecated" in row:
            warnings += f"npm warn deprecated {name}@{row['version']}: {row['deprecated']}\n".encode()
    if err != warnings:
        raise AssertionError((label, "deprecation output", err, warnings))
    if reuse:
        expected = Counter({k: v for k, v in expected.items() if v == 1})
    # normalize_cache has already checked the raw timestamps and checksums.
    # Each extraction that missed must have appended a separate row.
    actual = Counter()
    for path, item in files.items():
        if path.startswith("cache/_cacache/index-v5/") and item[0] == "file":
            for row in item[2].splitlines():
                if row:
                    record = json.loads(row.split(b"\t", 1)[1].replace(b'"time":<entry>', b'"time":0'))
                    actual[record["integrity"]] += 1
    if actual != expected:
        raise AssertionError((label, (actual - expected).most_common(3), (expected - actual).most_common(3)))


def check_nested_install(npm, binary, isolated_env):
    files, slots = nested_project()
    warm = warm_duplicates(files, slots)
    cases = [
        ("ci", 1264), ("install", 1264), ("ci --omit=dev", 242), ("ci --omit=optional", 1260),
        ("ci --omit=dev --omit=optional", 241), ("ci --prefer-online", 1264),
        ("ci --include=dev --omit=dev", 1264), ("ci --no-bin-links", 1264),
    ]
    for i, (command, count) in enumerate(cases + [("ci", 1264), ("ci --prefer-online", 1264)]):
        warmed = i >= len(cases)
        case = install(command + " --no-fund --os=linux --cpu=x64", warm if warmed else files)
        label = f"nested-local-{i}"
        a, b = pair(npm, binary, isolated_env, case, label)
        if a != b:
            changed = [k for k in sorted(a[3].keys() | b[3].keys()) if a[3].get(k) != b[3].get(k)]
            raise AssertionError((label, command, a[0], b[0], a[1][:300], b[1][:300], a[2][:300], b[2][:300],
                                  changed[:10]))
        check_graph(label, slots, b, count, warmed and "--prefer-online" not in command)
    print("Nested installation: 10 CLI pairs, 1306 slots, 1178 archives, 52 shared cache entries verified.")
