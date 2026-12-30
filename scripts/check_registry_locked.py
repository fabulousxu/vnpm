"""load-actual.js and reify.js after a lock-only archive change.

Keep npm's stale result as a separate observation. The positive control
runs npm on the same files, paths and cache with the original hidden lock
restored just before installation. Also compare to a clean npm ci.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
import os
from pathlib import Path
import tempfile

from check_cli import worker_count
from check_install_registry import archive, integrity
from check_ls import files
from check_patch_cycle import capture
from check_reify import install
from check_save_ranges import FLAGS, METADATA
from mock_registry import Registry, Reply, compare_results
from reference import BIN


SLOT = "node_modules/host"
DIR = "project/" + SLOT
NAMES = ("host", "plain")
VERSIONS = ("1.0.0", "2.0.0")
PUBLIC, HIDDEN = METADATA[1:]


def request(package):
    name, version = package
    return "host@" + ("" if name == "host" else "npm:" + name + "@") + version


def registry(digests):
    blobs = {}
    for name, version in product(NAMES, VERSIONS):
        path = f"{name}/-/{name}-{version}.tgz"
        blobs[path] = archive({"name": name, "version": version})

    def serve(url, method, path, headers, body):
        name = path[1:]
        if name in blobs:
            return Reply(blobs[name])
        if name not in NAMES:
            raise AssertionError(path)
        versions = {}
        for version in VERSIONS:
            path = f"{name}/-/{name}-{version}.tgz"
            dist = {"tarball": url + path}
            if digests:
                dist["integrity"] = integrity(blobs[path])
            versions[version] = {"name": name, "version": version, "dist": dist}
        return Reply({"name": name, "dist-tags": {"latest": VERSIONS[-1]}, "versions": versions})

    return serve


def check_state(title, row, disk, lock, linked):
    code, out, err, tree, _ = row
    if code or err:
        raise AssertionError((title, code, out, err))
    slot = DIR
    if tree[slot][0] == "link":
        slot = os.path.normpath(os.path.join(os.path.dirname(slot), tree[slot][1]))
    pkg = json.loads(tree[slot + "/package.json"][2])
    if (pkg["name"], pkg["version"]) != disk:
        raise AssertionError((title, disk, pkg))
    # Linked hidden records use physical store paths. Their full bytes
    # are checked against npm along with all symlinks and contents.
    for filename in ([PUBLIC] if linked else [PUBLIC, HIDDEN]):
        info = json.loads(tree[filename][2])["packages"][SLOT]
        if (info.get("name", "host"), info["version"]) != lock:
            raise AssertionError((title, lock, info))


def check_registry_locked(npm, binary, isolated_env):
    initial = install("i", files({"": {"name": "app", "version": "1.0.0"}}))
    original = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
    raw = Path(tempfile.mkdtemp(prefix="registry-locked-", dir=BIN.parent))

    def run(item):
        index, (layout, old, new, digests) = item
        title = f"{raw.name}-{index}"
        linked = layout == "linked"
        stale = old != new and not linked
        flags = [*FLAGS, "--install-strategy=" + layout]
        steps = [("install " + request(old), None),
                 ("install " + request(new) + " --package-lock-only", None),
                 ("install", None), ("ci", None)]
        with Registry(registry(digests)) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td) / "fixture"

            def observe(label, cmd, workflow):
                return capture(root, server, isolated_env, initial, cmd, workflow, flags, title, label)

            before, ref = observe("npm", original, steps)
            start, result = observe("vnpm", [binary], steps)
            if before != start:
                raise AssertionError((title, "different initial projects"))
            for i in (0, 1, 3):
                compare_results(f"{title} {i}", ref[i], result[i])
            check_state(title, result[0], old, old, linked)
            check_state(title, result[1], old, new, linked)
            check_state(title, ref[2], old if stale else new, new, linked)
            check_state(title, result[2], new, new, linked)
            check_state(title, result[3], new, new, linked)
            if not stale:
                compare_results(f"{title} install", ref[2], result[2])
                return 0

            def restore(cwd):
                (cwd / "node_modules/.package-lock.json").write_bytes(ref[0][3][HIDDEN][2])

            fixed, control = observe("control", original, [*steps[:2], ("install", restore), steps[3]])
            if before != fixed:
                raise AssertionError((title, "different control project"))
            for i, (expected, actual) in enumerate(zip(control, result, strict=True)):
                compare_results(f"{title} control {i}", expected, actual)
            if (ref[2][4] or json.loads(ref[2][1])["changed"] or
                    json.loads(result[2][1])["changed"] != 1 or
                    [r[:2] for r in result[2][4]] != [("GET", f"/{new[0]}/-/{new[0]}-{new[1]}.tgz")]):
                raise AssertionError((title, ref[2][:3], result[2][:3], result[2][4]))
            # Retain the differing outputs, files and requests along with
            # the original cache rows saved by capture.
            (raw / f"{index}.txt").write_text(repr((layout, old, new, digests, ref[2], result[2], control[2])))
            return 1

    cases = product(("hoisted", "nested", "shallow", "linked"),
                    product(NAMES, VERSIONS[:1]), product(NAMES, VERSIONS), (True, False))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = list(pool.map(run, enumerate(cases)))
    if len(counts) != 64 or sum(counts) != 36:
        raise AssertionError(counts)
    print(f"Registry lock-only: 220 steps match, 36 stale npm installs checked against recovery and ci. {raw}")


def check_registry_recovery(npm, binary, isolated_env):
    """Both URL-free locks and missing digests. Keep a working npm control
    by restoring the prior archive URL before each recovery attempt."""
    initial = install("i", files({"": {"name": "app", "version": "1.0.0"}}))
    original = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
    raw = Path(tempfile.mkdtemp(prefix="registry-recovery-", dir=BIN.parent))
    omit = " --omit-lockfile-registry-resolved"

    def run(job):
        i, ((old, new), digests, attempt) = job
        title = f"{raw.name}-{i}"
        steps = [("install " + request(old), None),
                 ("install " + request(new) + " --package-lock-only" + omit, None),
                 ("install" + attempt + omit, None), ("install" + omit, None), ("ci" + omit, None)]
        with Registry(registry(digests)) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td) / "fixture"

            def observe(label, cmd, workflow):
                return capture(root, server, isolated_env, initial, cmd, workflow, FLAGS, title, label)

            before, ref = observe("npm", original, steps)
            start, result = observe("vnpm", [binary], steps)

            def restore(cwd):
                (cwd / "node_modules/.package-lock.json").write_bytes(ref[0][3][HIDDEN][2])

            controlled = [*steps[:2], (steps[2][0], restore), (steps[3][0], restore if attempt else None), steps[4]]
            fixed, control = observe("control", original, controlled)
            if start != before or fixed != before:
                raise AssertionError((title, "different initial projects"))
            (raw / f"{i}.txt").write_text(repr((old, new, digests, attempt, ref, result, control)))
            for k in [0, 1]:
                compare_results(f"{title} upstream {k}", ref[k], result[k])
            for k in [0, 1, 3, 4]:
                compare_results(f"{title} control {k}", control[k], result[k])
            for path in (PUBLIC, HIDDEN):
                entry = json.loads(result[1][3][path][2])["packages"][SLOT]
                if "resolved" in entry or ("integrity" in entry) != digests:
                    raise AssertionError((title, entry))
            check_state(title, ref[2], old, new, False)
            check_state(title, ref[3], old, new, False)
            check_state(title, ref[4], new, new, False)
            check_state(title, result[3], new, new, False)
            check_state(title, result[4], new, new, False)
            if ref[4][3][DIR + "/package.json"] != result[3][3][DIR + "/package.json"]:
                raise AssertionError((title, "wrong manifest after recovery"))
            status, out, err, state, requests = result[2]
            if attempt:
                # Preview and failed offline installation preserve every
                # original byte, including their distinct hidden locks.
                prior = {**ref[1][3], HIDDEN: ref[0][3][HIDDEN]}
                if control[2][3] != prior or state != ref[1][3] or requests:
                    raise AssertionError((title, "files or requests changed before recovery"))
                compare_results(title, (*control[2][:3], ref[1][3], control[2][4]), result[2])
                if attempt == " --offline":
                    if status != 1 or json.loads(out)["error"]["code"] != "ENOTCACHED" or b"ENOTCACHED" not in err:
                        raise AssertionError((title, status, out, err))
                elif status or json.loads(out)["changed"] != 1:
                    raise AssertionError((title, status, out, err))
            else:
                compare_results(title, control[2], result[2])
                check_state(title, result[2], new, new, False)
            recovered = result[3 if attempt else 2]
            name, version = new
            paths = [("GET", "/" + name), ("GET", f"/{name}/-/{name}-{version}.tgz")]
            if [r[:2] for r in recovered[4]] != paths or json.loads(recovered[1])["changed"] != 1:
                raise AssertionError((title, recovered[4], recovered[1]))
            return len(result)

    one, two, alias = ("host", "1.0.0"), ("host", "2.0.0"), ("plain", "1.0.0")
    jobs = product(((one, two), (one, alias), (alias, one)), (True, False), ("", " --dry-run", " --offline"))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        count = sum(pool.map(run, enumerate(jobs)))
    if count != 90:
        raise AssertionError(count)
    print(f"Registry recovery: {count} steps, including 6 offline refusals and 6 previews. {raw}")
