"""Standalone strict checks in the installer. All hook commands are local markers."""

from dataclasses import replace
from pathlib import Path
import tempfile

from check_arborist_reify import collect
from check_dependency_scripts import dcase, ALLOW, DENY, TRACE
from reference import BIN
from tree_doctor import compare


ROOT = ("predependencies", "dependencies", "postdependencies")
BYPASS = "--dangerously-allow-all-scripts"


def fixture(cmd, **kw):
    return dcase(cmd + " --offline", r={"scripts": {e: TRACE for e in ROOT}}, text=True, **kw)


def rejected():
    for cmd in ("reify", "prune"):
        for params in ({}, {"link": True}, {"locked": True}, {"link": True, "locked": True},
                       {"dependency": "optionalDependencies"}):
            for flags in ("--strict-allow-scripts", "--strict-allow-scripts=0", "--strictAllowScripts=true",
                          "--strict-allow-scripts --allow-scripts=p"):
                for mode in ("--loglevel=info", "--quiet", "--loglevel=silent"):
                    args = f"{cmd} {flags} {mode}"
                    for policy in (None, ALLOW, DENY):
                        yield fixture(args, policy=policy, **params), params.get("link", False)


def accepted():
    for cmd in ("reify", "prune"):
        for flags in ("--strict-allow-scripts=false", "--allow-scripts=p", "--strict-allow-scripts --dry-run",
                      "--strict-allow-scripts --package-lock-only", "--strict-allow-scripts --ignore-scripts",
                      f"--strict-allow-scripts {BYPASS} --ignore-scripts", f"--strict-allow-scripts {BYPASS}"):
            for params in ({}, {"link": True}, {"workspace": True}):
                yield fixture(f"{cmd} --quiet {flags}", policy=ALLOW, **params)
        yield fixture(f"{cmd} --quiet --strict-allow-scripts", workspace=True)


def strict_frames(npm, stream, link):
    root = npm / "workspaces/arborist/lib"
    rebuild = root / "arborist/rebuild.js"
    reify = root / "arborist/reify.js"
    calls = [
        f"strictAllowScriptsError ({root}/unreviewed-scripts.js:98:5)",
        f"#checkStrictScripts ({rebuild}:296:13)",
    ]
    calls += [f"Arborist.rebuild ({rebuild}:66:31)"] if link else [
        f"#buildQueues ({rebuild}:212:31)",
        f"async #build ({rebuild}:153:5)",
        f"async Arborist.rebuild ({rebuild}:70:5)",
    ]
    calls += [f"async #reifyPackages ({reify}:366:11)", f"async Arborist.reify ({reify}:151:7)"]
    for lead in (b"<pid> error ", b""):
        stack = b"".join(b"\n" + lead + b"    at " + call.encode() for call in calls) + b" {\n"
        if stream.count(stack) != 1:
            raise AssertionError((stack, stream))
        stream = stream.replace(stack, b" {\n")
    if stream.count(b"ESTRICTALLOWSCRIPTS") != 2:
        raise AssertionError(stream)
    return stream


def check_strict(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="strict-", dir=dest))
    tests, links = zip(*rejected())
    fresh = sum(links)
    # Keep both the fresh-directory rollback and a control with the
    # node_modules directory already present.
    existing = [replace(c, dirs=("project/node_modules",)) for c, link in zip(tests, links) if link]
    for i, c, _, a, b in collect(npm, root / "denied", list(tests) + existing):
        link = i >= len(tests) or links[i]
        if a[:2] != (1, b"") or b[:2] != (1, b""):
            raise AssertionError((i, c.args, a[:2], b[:2], root))
        if "--loglevel=silent" in c.args:
            if a[2] or b[2]:
                raise AssertionError((i, a[2], b[2], root))
            err = b""
        else:
            err = strict_frames(npm, a[2], link)
        expected = [("project/node_modules", ("dir",), None)] if link and i < len(tests) else []
        issues = compare((a[0], a[1], err, a[3]), b)
        if issues != expected or any(k.endswith("/calls") for result in [a,b] for k in result[3]):
            raise AssertionError((i, c.args, issues, root))
    controls = list(accepted())
    for i, c, issues, a, b in collect(npm, root / "accepted", controls):
        if issues or a[0] or b[0]:
            raise AssertionError((i, c.args, a[0], b[0], issues, root))
    print(f"Arborist strict: {len(tests)+len(existing)-fresh} refusals, {fresh} rollback differences, "
          f"{len(controls)} successful controls. Raw results at {root}.")
