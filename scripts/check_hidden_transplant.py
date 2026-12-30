"""Re-rooting load-actual.js when build-ideal-tree.js has no public lock."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
import os

from check_cli import worker_count
from check_ls import files
from check_patch_cycle import observe_sequence
from check_reify import install
from check_save_ranges import FLAGS, METADATA, registry


def stale(cwd):
    # Newer than the hidden lock even on filesystems with coarse timestamps.
    stamp = (cwd / "node_modules/.package-lock.json").stat().st_mtime + 60
    os.utime(cwd / "node_modules/host", (stamp, stamp))


def edit(cwd):
    path = cwd / "package.json"
    pkg = json.loads(path.read_text())
    pkg["dependencies"] = {"host": "1"}
    path.write_text(json.dumps(pkg))


def hide_lock(cwd):
    (cwd / "node_modules/.package-lock.json").rename(cwd / "saved-hidden")


def move_package(cwd):
    (cwd / "node_modules/host").rename(cwd / "saved-package")


STEPS = {
    "repeat": ("install", None),
    "drop": ("install", hide_lock),
    "stale": ("install", stale),
    "prune": ("prune", None),
    "change": ("install", edit),
    "extra": ("install plain@1", None),
    "lock": ("install --package-lock-only", None),
    "remove": ("uninstall host", None),
    "preview": ("install --dry-run", None),
    "bare": ("install --no-package-lock", None),
    "missing": ("install", move_package),
    "rm": ("uninstall unknown", None),
}


def check_hidden_transplant(npm, binary, isolated_env):
    serve = registry()

    def run(case):
        layout, field, spec, op = case
        title = f"transplant-{layout}-{field}-{'alias' if 'npm:' in spec else 'direct'}-{op}"
        root = {"name": "app", "version": "1.0.0"}
        if field:
            root[field] = {"plain": "1"}
        initial = install("i", files({"": root}))
        commands = [(f"install {spec} --no-save", None), STEPS[op]]
        _, rows = observe_sequence(npm, binary, isolated_env, title, serve, initial, commands,
                                   [*FLAGS, "--install-strategy=" + layout])
        first, final = rows
        path = "project/node_modules/host"
        if first[0] or final[0] or path not in first[3] or METADATA[1] in first[3] or METADATA[2] not in first[3]:
            raise AssertionError((case, [r[:3] for r in rows]))
        if op != "extra" and final[4]:
            raise AssertionError((case, "unexpected download", final[4]))
        public = final[3].get(METADATA[1])
        if (public is None) != (op in ("preview", "bare")):
            raise AssertionError((case, "unexpected project lock state"))
        kept = op in ("repeat", "prune", "change", "lock")
        if public and ("node_modules/host" in json.loads(public[2])["packages"]) != kept:
            raise AssertionError((case, "wrong logical slot", public))
        # The linked store projects reachable links independently of the
        # logical inventory. In particular a retained alias may be absent
        # on disk after the manifest is edited to name a different package.
        physical = kept or op in ("preview", "bare")
        if layout == "linked":
            physical = op in ("lock", "preview") or (op == "change" and spec == "host@1")
        if (path in final[3]) != physical:
            raise AssertionError((case, "wrong physical slot"))
        return len(rows)

    cases = product(["hoisted", "nested", "linked"], [None, "dependencies", "devDependencies"],
                    ["host@1", "host@npm:plain@1"], STEPS)
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        total = sum(pool.map(run, cases))
    if total != 432:
        raise AssertionError(total)
    print(f"Installed tree transplant: {total} steps match with hidden, stale and missing lock data.")
