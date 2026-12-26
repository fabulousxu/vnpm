"""Stateful test/lib/commands/patch.js cases using only synthetic loopback tarballs."""

import json
import re
import subprocess

from check_archive import package_bytes
from check_cli import Case
from check_completion import candidate
from check_install_registry import integrity
from check_patch_add import canonical
from check_patch_cycle import observe_sequence
from check_registry_cli import pair as registry_pair
from mock_registry import Reply, compare_results
from offline_pair import pair


MANIFEST = "project/package.json"
LOCK = "project/package-lock.json"
PATCH = "project/patches/patch-me@1.0.0.patch"
SOURCE = "project/node_modules/patch-me/index.js"
MARKER = "project/edit/.npm-patch-update.json"
ORIGINAL = 'module.exports = function () { return "original" }\n'
PATCHED = 'module.exports = "patched"\n'
PREVIOUS = "previous patch bytes\n"


def compact(doc):
    return json.dumps(doc, separators=(",", ":"))


def project(name):
    return {"name": "root-project", "version": "1.0.0", "dependencies": {name: "^1.0.0"}}


def sources(name, first=ORIGINAL, second=None, *, gyp=False):
    packages, archives = {}, {}
    for version, source in [("1.0.0", first), ("2.0.0", second)]:
        if source is None:
            continue
        pkg = {"name": name, "version": version}
        extra = {"package/index.js": source}
        if gyp:
            extra["package/binding.gyp"] = "{}"
        path = f"{name}/-/{name}-{version}.tgz"
        blob = package_bytes(pkg, extra=extra)
        archives["/" + path] = blob
        packages[version] = (pkg, path, integrity(blob))

    def respond(base, method, path, headers, body):
        if method != "GET" or body:
            raise AssertionError((name, method, path, body))
        if path in archives:
            return Reply(archives[path])
        if path != "/" + name:
            raise AssertionError((name, path))
        versions = {v: {**pkg, "dist": {"tarball": base + url, "integrity": digest}}
                    for v, (pkg, url, digest) in packages.items()}
        return Reply({"name": name, "dist-tags": {"latest": max(versions)}, "versions": versions})

    return respond


def checked(tools, number, serve, initial, steps, *, strict=None, failure=None, control=None):
    flags = ["--json", "--no-audit"]
    if strict is None:
        flags.append("--ignore-scripts")
    else:
        flags.append("--strict-allow-scripts=" + str(strict).lower())
    before, observations = observe_sequence(*tools, f"rollback-{number}", serve, initial, steps, flags)
    for i, (status, out, err, state, _) in enumerate(observations):
        expected = failure if i == len(steps) - 1 else None
        if expected:
            if (status != 1 or json.loads(out)["error"]["code"] != expected
                    or b"npm error code " + expected.encode() not in err):
                raise AssertionError((number, i, expected, status, out, err))
        elif status:
            raise AssertionError((number, i, status, out, err))
        calls = state.get("script-calls")
        if i == control:
            if not calls or calls[2] != b"-c\nnode-gyp rebuild\n":
                raise AssertionError((number, i, "script recorder control", calls))
        elif calls is not None:
            raise AssertionError((number, i, "unexpected implicit lifecycle", calls))
    return before, observations


def strict_project(base, allow=None, previous=None, *, edit=True):
    root = project("patch-me")
    lock = {"name": root["name"], "version": root["version"], "lockfileVersion": 3,
            "requires": True, "packages": {
                "": root, "node_modules/patch-me": {
                    "version": "1.0.0", "resolved": base + "patch-me/-/patch-me-1.0.0.tgz"}}}
    if allow is not None:
        root = {**root, "allowScripts": {"patch-me": allow}}
    data = {MANIFEST: compact(root), LOCK: compact(lock)}
    if not edit:
        return Case("", files=data)
    data.update({
        "project/edit/package.json": compact({"name": "patch-me", "version": "1.0.0"}),
        "project/edit/index.js": PATCHED, "project/edit/binding.gyp": "{}",
        # Record attempted scripts without executing their command strings.
        "shell": '#!/bin/sh\nprintf "%s\\n" "$@" >> "{BASE}/script-calls"\n',
    })
    if previous is not None:
        data[PATCH] = previous
    return Case("", files=data, env={"npm_config_script_shell": "{BASE}/shell"}, executable=("shell",))


def without_policy(manifest):
    pkg = json.loads(manifest)
    del pkg["allowScripts"]
    return compact(pkg).encode()


def remove_policy(cwd):
    manifest = cwd / "package.json"
    manifest.write_bytes(without_policy(manifest.read_bytes()))


def check_committed(state):
    rules = json.loads(state[MANIFEST][2])["patchedDependencies"]
    if (rules != {"patch-me@1.0.0": PATCH.removeprefix("project/")} or "project/edit" in state
            or b"\n+" + PATCHED.encode() not in state[PATCH][2] or state[SOURCE][2] != PATCHED.encode()):
        raise AssertionError(("missing commit", rules, state.get(PATCH), state.get(SOURCE)))


def strict_cycles(tools):
    # #2–5: approved and denied policies, with and without strict review.
    serve = sources("patch-me", gyp=True)
    commit, remove = "patch commit edit", "patch rm patch-me"
    for number, (allow, strict) in enumerate([(True, False), (True, True), (False, False), (False, True)], 2):
        initial = lambda base: strict_project(base, allow)
        steps = [(commit, None), (remove, None)]
        if number == 2:
            # Positive control after the two observed steps. This proves the
            # recorder sees a real implicit install attempt for this tarball.
            steps.append(("rebuild patch-me", None))
        _, rows = checked(tools, number, serve, initial, steps, strict=strict,
                          control=2 if number == 2 else None)
        added, removed = rows[:2]
        check_committed(added[3])
        state = removed[3]
        if (PATCH in state or "patchedDependencies" in json.loads(state[MANIFEST][2])
                or state[SOURCE][2] != ORIGINAL.encode()):
            raise AssertionError((number, "patch not removed", state.get(PATCH), state.get(SOURCE)))

    # #7, #8 and #14: exact prior bytes, including the preexisting v3 lock.
    for number, previous, extra, error in [
            (7, None, "", "ESTRICTALLOWSCRIPTS"), (8, PREVIOUS, "", "ESTRICTALLOWSCRIPTS"),
            (14, None, " --allow-scripts=patch-me", "EALLOWSCRIPTS")]:
        initial = lambda base: strict_project(base, previous=previous)
        before, (failed,) = checked(tools, number, serve, initial, [(commit + extra, None)],
                                    strict=True, failure=error)
        after = failed[3]
        for path in [MANIFEST, LOCK, PATCH, *[p for p in before if p.startswith("project/edit")]]:
            if before.get(path) != after.get(path):
                raise AssertionError((number, path, before.get(path), after.get(path)))

    # #9: after a successful commit, remove the policy and attempt strict rm.
    _, (added, failed) = checked(tools, 9, serve, lambda base: strict_project(base, True),
                                 [(commit, None), (remove, remove_policy)], strict=True,
                                 failure="ESTRICTALLOWSCRIPTS")
    check_committed(added[3])
    before, after = added[3], failed[3]
    if after[MANIFEST] != (*before[MANIFEST][:2], without_policy(before[MANIFEST][2])):
        raise AssertionError((9, MANIFEST, after[MANIFEST]))
    for path in [LOCK, PATCH, SOURCE]:
        if after[path] != before[path]:
            raise AssertionError((9, path, before[path], after[path]))


def edgeless(tools):
    # #18: an actual extraneous installation, with no incoming edge.
    initial = Case("patch add patch-me --ignore-scripts --no-audit", files={
        MANIFEST: compact({"name": "root-project", "version": "1.0.0"}),
        "project/node_modules/patch-me/package.json": compact({"name": "patch-me", "version": "1.0.0"})})
    a, b = registry_pair("patch_add", (3018, (initial, sources("patch-me"))), *tools)
    a = canonical("edgeless-npm", "patch-me@1.0.0", a)
    b = canonical("edgeless-vnpm", "patch-me@1.0.0", b)
    compare_results("patch.js #18", a, b)
    if a[3]["tmp/npm-patch/<edit>/index.js"][2] != ORIGINAL.encode():
        raise AssertionError("did not extract the edgeless dependency")


def rename_patch(cwd):
    pkg = json.loads((cwd / "package.json").read_bytes())
    key = "patch-me@1.0.0"
    rules = pkg["patchedDependencies"]
    (cwd / rules[key]).rename(cwd / "patches/renamed.patch")
    rules[key] = "patches/renamed.patch"
    (cwd / "package.json").write_text(compact(pkg))


def edit_source(text):
    def edit(cwd):
        (cwd / "edit/index.js").write_text(text)
    return edit


def path_drift(tools):
    # #21: move only the patch path. The digest and installed source stay fixed.
    changed = 'module.exports = () => "patched"\n'
    initial = lambda base: strict_project(base, edit=False)
    steps = [("install", None), ("patch add patch-me --edit-dir=edit", None),
             ("patch commit edit", edit_source(changed)), ("ci", rename_patch)]
    _, (_, _, added, refused) = checked(tools, 21, sources("patch-me"), initial, steps, failure="EUSAGE")
    old, new = added[3], refused[3]
    locked = json.loads(old[LOCK][2])["packages"]["node_modules/patch-me"]["patched"]
    if (b"package-lock.json are in sync" not in refused[2] or old[LOCK] != new[LOCK]
            or locked != {"path": PATCH.removeprefix("project/"), "integrity": integrity(old[PATCH][2])}
            or PATCH in new or new["project/patches/renamed.patch"] != old[PATCH]
            or old[SOURCE] != new[SOURCE] or new[SOURCE][2] != changed.encode()):
        raise AssertionError((21, locked, refused[:3]))


def resolve_without_change(cwd):
    path = cwd / "edit/index.js"
    clean, count = re.subn(r"<<<<<<<[^\n]*\n([\s\S]*?)=======\n[\s\S]*?>>>>>>>[^\n]*\n", r"\1",
                           path.read_text())
    if count != 1 or clean != "a\nBB\nc\n":
        raise AssertionError(("unexpected conflict", path.read_text()))
    path.write_text(clean)


def foreign_marker(cwd):
    edit_source("patched\n")(cwd)
    (cwd / "edit/.npm-patch-update.json").write_text(
        compact({"name": "other-pkg", "removeKey": "other-pkg@9.9.9"}))


def updates(tools):
    for number, name, baseline, change, target in [
            (38, "upd-strict", "a\nb\nc\n", "AA\nb\nc\n", "a\nb\nCC\n"),
            (43, "upd-noop-retry", "a\nb\nc\n", "a\nMINE\nc\n", "a\nBB\nc\n"),
            (63, "upd-foreign", "a\n", "patched\n", None)]:
        initial = Case("", files={MANIFEST: compact(project(name))})
        steps = [("install", None), (f"patch add {name} --edit-dir=edit", None),
                 ("patch commit edit", foreign_marker if number == 63 else edit_source(change))]
        if target:
            steps.append((f"patch update {name} --to=2.0.0 --edit-dir=edit", None))
        if number == 43:
            steps.extend([("patch commit edit", resolve_without_change), ("patch commit edit", edit_source(change))])
        _, rows = checked(tools, number, sources(name, baseline, target), initial, steps,
                          strict=True if number == 38 else None)
        old = f"patches/{name}@1.0.0.patch"
        new = f"patches/{name}@2.0.0.patch"
        added, final = rows[2][3], rows[-1][3]
        installed = f"project/node_modules/{name}/index.js"
        if (json.loads(added[MANIFEST][2])["patchedDependencies"] != {f"{name}@1.0.0": old}
                or added[installed][2] != change.encode() or b".npm-patch-update" in added["project/" + old][2]):
            raise AssertionError((number, "initial commit or foreign marker", added[MANIFEST], added[installed]))
        if target:
            if (json.loads(final[MANIFEST][2])["patchedDependencies"] != {f"{name}@2.0.0": new}
                    or "project/" + old in final or final[installed] != added[installed] or "project/edit" in final
                    or (b"+AA\n" if number == 38 else b"+MINE\n") not in final["project/" + new][2]):
                raise AssertionError((number, "failed to rebase", final[MANIFEST]))
        if number == 43:
            conflict, noop = rows[3], rows[4]
            marker = conflict[3][MARKER]
            if (b"Resolve the conflicts in: " not in conflict[1] or b"no changes detected" not in noop[2]
                    or json.loads(marker[2]) != {"name": name, "removeKey": f"{name}@1.0.0"}
                    or noop[3][MARKER] != marker or noop[3]["project/edit/index.js"][2] != target.encode()
                    or any(noop[3][path] != added[path] for path in [MANIFEST, LOCK, "project/" + old, installed])):
                raise AssertionError((number, "lost update state", marker, conflict[:3], noop[:3]))


def offline(tools):
    # #66: check both cursor depths including a complete package argument.
    for i, (words, expect) in enumerate([(["npm", "patch", ""], b"add\ncommit\nupdate\nls\nrm\n"),
                                        (["npm", "patch", "add", "x", ""], b"")]):
        a, b = pair(*tools, candidate(words), i, stdin=subprocess.DEVNULL)
        if a != b or a[:3] != (0, expect, b""):
            raise AssertionError((66, words, a, b))

    # #81–83: project config cannot authorize unused patches.
    data = {MANIFEST: compact({"name": "root", "version": "1.0.0",
                               "patchedDependencies": {"ghost@1.0.0": "patches/ghost.patch"}}),
            "project/patches/ghost.patch": "--- a/x\n+++ b/x\n"}
    for number, flag, config in [(81, "", {}), (82, " --allow-unused-patches", {}),
                                 (83, "", {"project/.npmrc": "allow-unused-patches=true"})]:
        case = Case("install --ignore-scripts --json --no-audit" + flag, files=data | config)
        a, b = pair(*tools, case, number, stdin=subprocess.DEVNULL)
        if (a != b or a[0] != int(number != 82) or (number != 82 and
                (json.loads(a[1])["error"]["code"] != "EPATCHUNUSED" or b"EPATCHUNUSED" not in a[2]))):
            raise AssertionError((number, case.args, a, b))


def check_patch_rollback(npm, binary, isolated_env):
    tools = npm, binary, isolated_env
    offline(tools)
    edgeless(tools)
    strict_cycles(tools)
    path_drift(tools)
    updates(tools)
    print("Patch state: strict review, metadata rollback, ci path drift, update retry, markers and option scope match.")
