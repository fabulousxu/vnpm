"""Git source changes in dep-valid.js and commands/ci.js.

Use the original input for the upstream observation, then validate the
entire repaired project against a separate pinned, clean npm installation.
The source repository and every working directory are disposable.
"""

from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import json
import posixpath
from pathlib import Path
import shutil
import tempfile

from check_cli import Case, fixture, snapshot, worker_count
from check_git_attributes import git
from check_git_checkout_matrix import repository
from check_git_install import APP, ENV, HIDDEN, NAMES, PUBLIC, address, check_pin, compare_cleanup, observe

SLOT = "node_modules/dep"
FILE = f"project/{SLOT}/package.json"
KEEP = f"project/{SLOT}/local"
ROOT, CHILD, OTHER = "", "apps/pkg", ".hidden"
OLD, CURRENT = "1.0.0", "2.0.0"


def owner(spec):
    return {"name": "app", "version": OLD, "dependencies": {"dep": spec}}


def previous(request, last, directory, version, resolved, layout):
    entry = {"name": NAMES[directory], "version": version, "resolved": resolved}
    lock = {"name": "app", "version": OLD, "lockfileVersion": 3, "requires": True,
            "packages": {"": owner(last), SLOT: entry}}
    files = {APP: json.dumps(owner(request))}
    if layout != "hidden":
        files[PUBLIC] = json.dumps(lock)
    if layout != "empty":
        pkg = {"name": NAMES[ROOT if layout == "lost" else directory], "version": version}
        files[FILE] = json.dumps(pkg)
        files[KEEP] = "must survive a failed ci"
        if layout != "uncached":
            files[HIDDEN] = json.dumps(dict(lock, packages={SLOT: entry}))
    return Case([], files=files, env=ENV)


def project(tree):
    return {k: v for k, v in tree.items() if k == "project" or k.startswith("project/")}


def rejected(tag, row, initial, message):
    code, out, err, state = row
    problem = json.loads(out)["error"]
    if (code != 1 or problem["code"] != "EUSAGE" or message not in problem["summary"] or
            b"npm error code EUSAGE" not in err or message.encode() not in err or project(state) != initial):
        raise AssertionError((tag, code, out, err, project(state), initial))


def changed(root, old, target, empty):
    def item(version):
        return {"name": "dep", "version": version, "path": str(root / "project" / SLOT)}

    report = {"add": [item(target)] if empty else [], "added": int(empty), "audited": 0,
              "change": [] if empty else [{"from": item(old), "to": item(target)}],
              "changed": int(not empty), "funding": 0, "remove": [], "removed": 0}
    return (json.dumps(report, indent=2) + "\n").encode()


def check_layout(npm, binary, isolated_env, work, strategy, previous_pin, spec, target):
    root = work / strategy
    option = "--install-strategy=" + strategy
    case = Case([], files={APP: json.dumps(owner(previous_pin))}, env=ENV)
    tag = f"locked-git-{work.name}-{strategy}"
    initial, updated, installed, rebuilt = observe(npm, binary, isolated_env, root, case, [
        ["install", option],
        ["install", option, "--package-lock-only", "dep@" + spec],
        ["install", option],
        ["ci", option],
    ], tag)
    for i, (code, out, err, tree) in enumerate((initial, updated, installed, rebuilt)):
        if code or err:
            raise AssertionError((tag, i, code, out, err))
        actual = json.loads(tree[PUBLIC][2])["packages"][SLOT]
        request = json.loads(tree[APP][2])["dependencies"]["dep"]
        if actual["resolved"] != (previous_pin if i == 0 else target) or request != (previous_pin if i == 0 else spec):
            raise AssertionError((tag, i, actual, request))
        pkg = f"project/{SLOT}"
        if tree[pkg][0] == "link":
            pkg = posixpath.normpath(posixpath.join(posixpath.dirname(pkg), tree[pkg][1]))
        if (not pkg.startswith("project/node_modules/") or
                json.loads(tree[pkg + "/package.json"][2]) != {"name": NAMES[CHILD], "version": CURRENT} or
                tree.get(pkg + "/selected.txt") != (("file", 0o644, b"third commit") if i >= 2 else None)):
            raise AssertionError((tag, i, pkg, tree))
    for key in initial[3].keys() | updated[3].keys():
        if key.startswith("project/node_modules/") and initial[3].get(key) != updated[3].get(key):
            raise AssertionError((tag, key, "lock-only changed installed files"))


def check_git_locked(npm, env, binary, isolated_env):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        repo = Path(td) / "source"
        ids = repository(repo, env)
        first, second = ids[OLD], ids[CURRENT]
        # Same package versions and directory, another commit with different bytes.
        for directory in NAMES:
            (repo / directory / "selected.txt").write_text("third commit")
        git(repo, env, "add", "--", "selected.txt", "apps/pkg/selected.txt", ".hidden/selected.txt")
        git(repo, env, "commit", "-qm", "same versions")
        third = git(repo, env, "rev-parse", "HEAD").decode().strip()
        before = snapshot(repo)
        url = "git+" + repo.as_uri()
        # Old selector and directory, new selector and directory, initial
        # state, and whether npm accepts this stale lock during ci.
        cases = [
            ("main", CHILD, "main", CHILD, "lost", True),
            ("main", ROOT, "main", CHILD, "full", True),
            ("main", ROOT, "main", CHILD, "empty", True),
            ("main", CHILD, "main", ROOT, "full", True),
            ("main", OTHER, "main", CHILD, "full", True),
            ("v1.0.0", CHILD, "main", CHILD, "full", False),
            ("v1.0.0", OTHER, "main", CHILD, "full", False),
            ("v1.0.0", ROOT, "main", ROOT, "hidden", False),
            ("v1.0.0", CHILD, "main", CHILD, "hidden", False),
            ("semver:^1", CHILD, "main", CHILD, "hidden", False),
            ("main", OTHER, "semver:^1", CHILD, "full", False),
            ("", ROOT, "HEAD", CHILD, "full", True),
            ("", CHILD, "HEAD", CHILD, "lost", True),
            (first, CHILD, second, CHILD, "full", True),
            (second, CHILD, third, CHILD, "full", True),
            (second, ROOT, third, ROOT, "full", True),
            (second, CHILD, third, CHILD, "uncached", True),
        ]

        def commit(ref):
            if ref in ("v1.0.0", "semver:^1", first):
                return first, OLD
            return (second if ref == second else third), CURRENT

        def compare(item):
            i, (prior, src, ref, dest, layout, stale) = item
            root = Path(td) / str(i)
            tag = f"locked-git-{Path(td).name}-{i}"
            previous_id, version = commit(prior)
            new_id, target = commit(ref)
            original = address(url, prior, src)
            request = address(url, ref, dest)
            old_dir = ROOT if layout == "lost" else src
            last = address(url, previous_id, old_dir)
            pin = address(url, new_id, dest)
            if last == pin:
                raise AssertionError((tag, "unchanged source"))
            case = previous(request, original, src, version, last, layout)
            root.mkdir()
            fixture(case, root, isolated_env)
            initial = project(snapshot(root))
            shutil.rmtree(root)

            def run(name, program, initial_case, *commands):
                return observe(npm, program, isolated_env, root, initial_case,
                               [cmd.split() for cmd in commands], tag + "-" + name)

            baseline, = run("upstream", None, case, "ci")
            ci, dry_ci, installed, rebuilt, steady = run(
                "vnpm", binary, case, "ci", "ci --dry-run", "install", "ci", "install")
            if layout == "hidden":
                message = "The `npm ci` command can only install with an existing"
            elif version != target:
                message = f"Invalid: lock file's dep@{version} does not satisfy dep@{target}"
            else:
                message = f"Invalid: Git source for dep@{target} does not match the lock file"
            rejected(tag, ci, initial, message)
            rejected(tag, dry_ci, initial, message)
            if stale:
                code, out, err, tree = baseline
                if (code or err or json.loads(out)["added"] != 1 or KEEP in tree or
                        json.loads(tree[PUBLIC][2])["packages"][SLOT]["resolved"] != last or
                        json.loads(tree[FILE][2]) != {"name": NAMES[old_dir], "version": version}):
                    raise AssertionError((tag, "upstream stale lock", baseline))
            else:
                rejected(tag, baseline, initial, message)
                if baseline != ci:
                    raise AssertionError((tag, "upstream rejection", baseline, ci))

            control = Case([], files={APP: json.dumps(owner(pin))}, env=ENV)
            clean, fixed_ci, fixed_repeat = run("pinned", None, control, "install", "ci", "install")
            if json.loads(clean[3][FILE][2]) != {"name": NAMES[dest], "version": target}:
                raise AssertionError((tag, clean))
            if (f"project/{SLOT}/selected.txt" in clean[3]) != (new_id == third):
                raise AssertionError((tag, "wrong commit"))
            record = {"name": NAMES[dest], "version": target, "resolved": pin}
            for key in (HIDDEN, PUBLIC):
                if json.loads(clean[3][key][2])["packages"][SLOT] != record:
                    raise AssertionError((tag, key, clean[3][key]))
            if clean[:3] != (0, changed(root, version, target, True), b""):
                raise AssertionError((tag, "clean add", clean[:3]))
            # Replacing a populated slot is a change. A clean control adds it.
            expected = (0, changed(root, version, target, layout == "empty"), b"", clean[3])
            def compare_pin(stage, reference, actual):
                # A fixed ID already appears twice in the lock. There are
                # no distinct request bytes to substitute in that case.
                if request == pin:
                    return compare_cleanup(tag + stage, reference, actual)
                return check_pin(tag + stage, reference, actual, request, pin)

            results = [compare_pin("-install", expected, installed), compare_pin("-ci", fixed_ci, rebuilt),
                       compare_pin("-steady", fixed_repeat, steady)]
            for cmd in ("install --no-save", "install --package-lock-only", "install --dry-run", "update"):
                if cmd == "install --package-lock-only":
                    row, recovered = run("lock-then-install", binary, case, cmd, "install")
                    results.append(compare_pin("-recover", expected, recovered))
                else:
                    row, = run(cmd.replace(" ", "-"), binary, case, cmd)
                code, out, err, tree = row
                if code or err:
                    raise AssertionError((tag, cmd, row))
                desired = project(installed[3])
                if cmd == "install --dry-run":
                    desired = initial
                elif cmd == "install --no-save":
                    desired = {k: v for k, v in desired.items() if k != PUBLIC}
                    if PUBLIC in initial:
                        desired[PUBLIC] = initial[PUBLIC]
                    else:
                        # Without a prior public lock, --no-save has no root
                        # name/version to copy into the hidden lock.
                        unsaved, = run("pinned-unsaved", None, control, cmd)
                        if (unsaved[:3] != clean[:3] or PUBLIC in unsaved[3] or
                                json.loads(unsaved[3][HIDDEN][2]) != {
                                    "lockfileVersion": 3, "requires": True, "packages": {SLOT: record}}):
                            raise AssertionError((tag, "pinned --no-save", unsaved))
                        desired[HIDDEN] = unsaved[3][HIDDEN]
                elif cmd == "install --package-lock-only":
                    desired = {**initial, PUBLIC: desired[PUBLIC]}
                expected_out = fixed_repeat[1] if cmd == "install --package-lock-only" else expected[1]
                if project(tree) != desired or out != expected_out:
                    raise AssertionError((tag, cmd, out, expected_out, project(tree), desired))
            return results

        with ThreadPoolExecutor(worker_count()) as pool:
            counts = Counter(status for results in pool.map(compare, enumerate(cases)) for status in results)
        for layout in ("hoisted", "nested", "shallow", "linked"):
            check_layout(npm, binary, isolated_env, Path(td), layout, address(url, second, CHILD),
                         address(url, "HEAD", CHILD), address(url, third, CHILD))
        if snapshot(repo) != before:
            raise AssertionError("lockfile repair modified the Git source")
    print(f"Git lock transitions: {len(cases)} cases, {sum(c[-1] for c in cases)} upstream stale ci "
          f"successes, {2 * len(cases)} protected ci failures, pinned controls {dict(counts)}, "
          f"{4 * len(cases)} update and install modes, 16 more steps across four layouts.")
