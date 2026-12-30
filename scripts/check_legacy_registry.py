"""Registry identity across public lockfiles.

Exercise #inflateAncientLockfile, dep-valid, can-place-dep and ci with
one registry and path per scenario. Keep npm's conflicting result intact
alongside independent controls for the corrected cases.
"""

from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from itertools import product
import json
from pathlib import Path
import tempfile

from check_cli import worker_count
from check_git_locked import project, rejected
from check_install_registry import integrity
from check_ls import files
from check_patch_cycle import capture
from check_registry_locked import DIR, HIDDEN, PUBLIC, SLOT, NAMES, VERSIONS, registry
from check_reify import install
from check_save_ranges import FLAGS
from mock_registry import Registry, compare_results
from reference import BIN


COMPACT = "application/vnd.npm.install-v1+json; q=1.0, application/json; q=0.8, */*"
KEEP = "project/node_modules/sentinel"
OLD = VERSIONS[0]


def dependency(name, version=OLD):
    return {"host": ("npm:plain@" if name == "plain" else "") + version}


def manifest(name, version=OLD):
    return files({"": {"name": "app", "version": OLD, "dependencies": dependency(name, version)}})


def locked(data, row):
    return {**data, PUBLIC: row[3][PUBLIC][2].decode()}


def amend(req, command, *, compact=False):
    method, path, headers, body = req
    updated = {**headers, "npm-command": "ci" if command.startswith("ci") else "install"}
    if compact:
        if headers["accept"] != "application/json" or headers["pacote-req-type"] != "packument":
            raise AssertionError(req)
        updated["accept"] = COMPACT
    return method, path, updated, body


def installed(row, path=DIR):
    pkg = json.loads(row[3][path + "/package.json"][2])
    return pkg["name"], pkg["version"]


@contextmanager
def scenario(npm, binary, isolated_env, raw, title, serve, url=True):
    original = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
    with Registry(serve) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "fixture"

        def run(label, data, command, version=1, *, candidate=False):
            flags = [*FLAGS, f"--lockfile-version={version}"]
            if not url:
                flags.append("--omit-lockfile-registry-resolved")
            before, (row,) = capture(root, server, isolated_env, install("i", data),
                                     [binary] if candidate else original, [(command, None)], flags,
                                     f"{raw.name}-{title}", label)
            (raw / f"{title}-{label}").write_text(repr((data, command, flags, before, row)))
            if not candidate and label.startswith("fresh") and (row[0] or row[2]):
                raise AssertionError((title, label, row[:3]))
            return before, row

        def pair(data, command, version=1, label=""):
            start, ref = run(label + "npm", data, command, version)
            before, got = run(label + "vnpm", data, command, version, candidate=True)
            if start != before:
                raise AssertionError((title, "different initial projects"))
            return start, ref, got

        yield run, pair


def same_target(tag, run, pair, name, version, digest, url, command):
    data = manifest(name, version)
    _, fresh = run("fresh", data, "i")
    _, ref, got = pair(locked(data, fresh), command)
    if installed(got) != (name, version) or got[0] or got[2]:
        raise AssertionError((tag, got[:3]))
    if name == "host" or (not url and not digest and command == "i"):
        compare_results(tag, ref, got)
        return 1
    # Preserve upstream defects: npm may fetch the slot name, lose the
    # alias from the lock(s), or compare the raw spec to the bare version.
    if digest:
        if (ref[0] or b"Could not fetch metadata for host@" not in ref[2] or
                b"EINTEGRITY" not in ref[2] or ref[4][0][1] != "/host"):
            raise AssertionError((tag, ref[:3], ref[4]))
    elif url:
        if (ref[0] or ref[2] or ref[4][0][1] != "/host" or ref[3][HIDDEN] == fresh[3][HIDDEN] or
                (command == "i" and ref[3][PUBLIC] == fresh[3][PUBLIC])):
            raise AssertionError((tag, ref))
    elif (ref[0] != 1 or json.loads(ref[1])["error"]["code"] != "EUSAGE" or
          ("npm:plain@" + version).encode() not in ref[2] or DIR in ref[3]):
        raise AssertionError((tag, ref))
    if url:
        # The same npm archive, cache and locks as a clean installation.
        # Inflation uses the abbreviated representation of the same document.
        meta, tar = fresh[4]
        requests = [amend(meta, command, compact=True), amend(tar, command)]
        control = (*fresh[:4], requests)
    else:
        # A v3 lock explicitly names the alias. Ask npm to emit v1 again.
        # ci leaves the public input untouched. No other files may differ.
        _, modern = run("fresh-v3", data, "i", 3)
        _, replay = run("modern", locked(data, modern), command)
        expected = b"npm warn shrinkwrap Converting lock file (package-lock.json) from v3 -> v1\n"
        if replay[0] or replay[2] != (b"" if command == "ci" else expected):
            raise AssertionError((tag, replay[:3]))
        state = replay[3].copy()
        if command == "ci":
            if state[PUBLIC] != modern[3][PUBLIC]:
                raise AssertionError((tag, "ci rewrote v3 input"))
            state[PUBLIC] = fresh[3][PUBLIC]
        control = (0, replay[1], b"", state, replay[4])
    compare_results(tag + " control", control, got)
    return 0

def replacement(tag, run, pair, old, lock, command, digest, url):
    new = "plain" if old == "host" else "host"
    _, original = run("fresh-old", manifest(old), "i", lock)
    _, fresh = run("fresh-new", manifest(new), "i", lock)
    data = locked(manifest(new), original)
    if command.startswith("ci"):
        data[KEEP] = "do not clean before validating"
    start, ref, got = pair(data, command, lock)
    # A v1 alias without either field also fails on npm, because it
    # compares the complete alias string with the version number.
    if command == "ci" and old == "plain" and lock == 1 and not digest and not url:
        rejected(tag, ref[:4], project(start),
                 "Invalid: lock file's host@npm:plain@1.0.0 does not satisfy host@1.0.0")
    elif ref[0] or installed(ref) != (old, OLD) or KEEP in ref[3]:
        raise AssertionError((tag, ref[:3], ref[4]))
    requests = [amend(original[4][0], command, compact=True)] if lock == 1 else []
    if command == "i":
        compare_results(tag + " fresh", (*fresh[:4], requests + fresh[4]), got)
        return
    message = f"Invalid: lock file installs {old} at {SLOT} instead of {new}"
    rejected(tag, got[:4], project(start), message)
    if got[4] != requests + [amend(fresh[4][0], command)]:
        raise AssertionError((tag, got[4], requests, fresh[4]))


def altered(tag, run, pair, mode, url, command):
    data = manifest("host")
    _, fresh = run("fresh", data, "i")
    mode.append(True)
    _, ref, got = pair(locked(data, fresh), command)
    requests = [r[1] for r in got[4]]
    if requests != (["/host", "/host/-/host-1.0.0.tgz"] if url else ["/host"]):
        raise AssertionError((tag, requests))
    # Keep the full JS error on disk. Its native stack is not a Lean
    # diagnostic. Both implementations must print the same warning and
    # handle the original digest and any subsequent fetch error identically.
    first, stack, tail = ref[2].partition(b"\nnpm warn old lockfile     at RegistryFetcher.manifest")
    last = b"npm warn old lockfile   code: 'EINTEGRITY'\nnpm warn old lockfile }\n"
    frames, end, rest = tail.partition(last)
    if (not stack or not end or b"build-ideal-tree.js:" not in frames or
            b"Error: Integrity checksum failed when using sha512:" not in first):
        raise AssertionError((tag, ref[2]))
    compare_results(tag, (*ref[:2], first + b"\n" + rest, *ref[3:]), got)
    if url:
        if got[0] or got[3] != fresh[3] or installed(got) != ("host", OLD):
            raise AssertionError((tag, got[:3]))
    elif got[0] != 1 or json.loads(got[1])["error"]["code"] != "EINTEGRITY" or DIR in got[3]:
        raise AssertionError((tag, got[:3]))


def altered_registry(mode):
    serve = registry(True)

    def reply(url, method, path, headers, body):
        response = serve(url, method, path, headers, body)
        if path == "/host" and mode:
            pkg = response.body["versions"][OLD]
            pkg["dist"]["integrity"] = integrity(b"different contents")
            pkg["dependencies"] = {"plain": "1"}
        return response

    return reply


def redirected_registry(name, filename):
    serve = registry(False)
    actual = f"/{name}/-/{name}-{OLD}.tgz"

    def reply(url, method, path, headers, body):
        request = actual if path == "/cdn/" + filename else path
        response = serve(url, method, request, headers, body)
        if path == "/" + name:
            response.body["versions"][OLD]["dist"]["tarball"] = url + "cdn/" + filename
        return response

    return reply


def redirected(tag, run, pair, name, filename, command):
    data = manifest(name)
    _, fresh = run("fresh", data, "i")
    start, ref, got = pair(locked(data, fresh), command)
    if command == "ci" and filename != "host-1.0.0.tgz":
        rejected(tag, ref[:4], project(start), "Invalid: lock file's host@ does not satisfy host@1.0.0")
    elif ref[0] or installed(ref) != (name, OLD):
        raise AssertionError((tag, ref[:3]))
    if installed(got) != (name, OLD):
        raise AssertionError((tag, got[:3]))
    meta, tar = fresh[4]
    compare_results(tag, (*fresh[:4], [amend(meta, command, compact=True), amend(tar, command)]), got)


def check_legacy_registry(npm, binary, isolated_env):
    raw = Path(tempfile.mkdtemp(prefix="legacy-registry-", dir=BIN.parent))

    def run(item):
        i, (which, args) = item
        tag = f"{which}-{i}"
        digest, url, command, *extra = args
        mode = []
        if which == "changed":
            serve = altered_registry(mode)
        elif which == "cdn":
            serve = redirected_registry(*extra)
        else:
            serve = registry(digest)
        with scenario(npm, binary, isolated_env, raw, tag, serve, url) as (execute, pair):
            if which == "v1":
                name, version = extra
                return same_target(tag, execute, pair, name, version, digest, url, command)
            if which == "cdn":
                redirected(tag, execute, pair, *extra, command)
            elif which == "replace":
                old, lock = extra
                replacement(tag, execute, pair, old, lock, command, digest, url)
            else:
                altered(tag, execute, pair, mode, url, command)
            return 0

    bits = [True, False]
    commands = ["i", "ci"]
    stable = list(product(bits, bits, commands, NAMES, VERSIONS))
    changes = list(product(bits, bits, commands, NAMES, [1, 2, 3]))
    altered_cases = list(product([True], bits, commands))
    addresses = list(product([False], [True], commands, NAMES,
                             ["plain-1.0.0.tgz", "host-1.0.0.tgz", "blob.tgz", "other-2.0.0.tgz"]))
    jobs = [(label, args) for label, rows in [("v1", stable), ("replace", changes),
                                             ("changed", altered_cases), ("cdn", addresses)] for args in rows]
    with ThreadPoolExecutor(worker_count()) as pool:
        matches = sum(pool.map(run, enumerate(jobs)))
    if matches != 18:
        raise AssertionError(matches)
    print(f"Legacy registry: {matches} direct matches, {len(stable) - matches} v1 controls, "
          f"{len(changes)} replacements and ci refusals, {len(altered_cases)} digest conflicts, "
          f"{len(addresses)} custom tarball paths. {raw}")

def member_data(owners, old, new):
    packages = {"": {"name": "root", "version": OLD, "workspaces": ["packages/*"]},
                **{"packages/" + k: {"name": k, "version": OLD} for k in ("a", "b")}}
    for loc, switch in owners:
        packages[loc]["dependencies"] = dependency(new if switch else old)
    return files(packages)


def provider(tree, member):
    parent = member + "/" if member else ""
    local = parent + SLOT
    return local if "project/" + local in tree else SLOT


def check_members(tag, row, owners, old, new):
    if row[0] or row[2]:
        raise AssertionError((tag, row[:3]))
    for path, switch in owners:
        expected = (new if switch else old, OLD)
        loc = provider(row[3], path)
        if installed(row, "project/" + loc) != expected:
            raise AssertionError((tag, path, loc, expected))
        for lock in (PUBLIC, HIDDEN):
            entry = json.loads(row[3][lock][2])["packages"][loc]
            if (entry.get("name", "host"), entry["version"]) != expected:
                raise AssertionError((tag, path, lock, entry))


def check_workspace_aliases(npm, binary, isolated_env):
    raw = Path(tempfile.mkdtemp(prefix="workspace-aliases-", dir=BIN.parent))

    def run(item):
        i, (old, owners, layout) = item
        tag = f"shared-{i}"
        new = "plain" if old == "host" else "host"
        data = member_data(owners, old, new)
        option = " --install-strategy=" + layout
        install_cmd = "i" + option
        ci = "ci" + option
        with scenario(npm, binary, isolated_env, raw, tag, registry(True)) as (execute, pair):
            _, baseline = execute("fresh", member_data(owners, old, old), install_cmd, 3)
            stale = locked(data, baseline)
            _, ref, update = pair(stale, install_cmd, 3)
            check_members(tag, ref, owners, old, old)
            check_members(tag, update, owners, old, new)
            _, original, fresh = pair(data, install_cmd, 3, "clean-")
            check_members(tag, fresh, owners, old, new)
            # Verify a healthy lock end to end with npm itself. Neither
            # command may change it or lose a nested dependency on replay.
            _, control, replay = pair(locked(data, update), ci, 3, "replay-")
            compare_results(tag, control, replay)
            check_members(tag, replay, owners, old, new)
            before, unguarded, result = pair({**stale, KEEP: "sentinel"}, ci, 3, "stale-")
            check_members(tag, unguarded, owners, old, old)
            if KEEP in unguarded[3] or original[0] or original[2]:
                raise AssertionError((tag, unguarded[:3], original[:3]))
            for member, switch in owners:
                if switch:
                    path = provider(baseline[3], member)
                    message = f"Invalid: lock file installs {old} at {path} instead of {new}"
                    rejected(tag, result[:4], project(before), message)
            return int(any(installed(original, "project/" + provider(original[3], member)) !=
                           (new if switch else old, OLD) for member, switch in owners))

    a, b = "packages/a", "packages/b"
    plans = [[("", True), (a, False)], [("", False), (a, True)],
             [(a, True), (b, False)], [(a, False), (b, True)], [(a, True)], [("", True), (a, True)]]
    cases = list(product(NAMES, plans, ["hoisted", "nested"]))
    with ThreadPoolExecutor(worker_count()) as pool:
        stale = sum(pool.map(run, enumerate(cases)))
    if stale != 12:
        raise AssertionError((raw, stale))
    print(f"Workspace registry aliases: {len(cases)} fresh installs ({stale} incorrect on npm), "
          f"updates, ci refusals and strict npm ci replays. {raw}")
