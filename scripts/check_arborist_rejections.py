"""Independent prune/reify rejection paths and visible rollback boundaries."""

from collections import Counter
from dataclasses import replace
from pathlib import Path
import tempfile

from check_arborist_hooks import BYPASS, ROOT
from check_arborist_ideal import online
from check_arborist_log import normalizer
from check_arborist_reify import collect, Reification
from check_cli import Case
from check_dependency_scripts import dcase, TRACE
from check_install_registry import package, route
from check_ls import files
from reference import BIN
from tree_doctor import compare


FAIL = "echo '  script-out  '; echo '  script-err  ' >&2; exit 7"
SHELL = "--script-shell=/no-such-shell-vnpm"


def example(cmd, body=FAIL, event="install", **kw):
    root = {ev: TRACE for ev in ROOT}
    scripts = {"preinstall": TRACE, "install": TRACE, "postinstall": TRACE}
    if event in ROOT:
        root[event] = body
    else:
        scripts[event] = body
    return dcase(f"{cmd} {BYPASS} --offline", scripts=scripts, r={"scripts":root}, text=True, **kw)


def sample(cmd):
    for opts in ("", "--foreground-scripts", "--colors", "--loglevel=error"):
        for body, more, ev in (
                (FAIL, "", "install"),
                (FAIL, "", "dependencies"),
                (FAIL, SHELL, "install"),
                ("kill -PIPE $$", "", "install"),
                ("kill -TERM $$", "", "install"),
                ("echo hello; exit 3", "--script-shell=/bin/bash", "install"),
                ("exit 5", "", "postinstall"),
                ("echo there; echo err >&2; printf 'xxx\\nyy\\n' >&2; exit 44", "", "predependencies"),
                (123, "", "install"),
                ("exit 1", "", "preinstall")):
            status = 0 if body == 123 else -15 if body == "kill -TERM $$" and opts == "--foreground-scripts" else 1
            yield example(f"{cmd} --loglevel=info {opts} {more}", body, ev), status, False, ev in ROOT


def dependent(cmd):
    for shape in ({}, {"dependency": "optionalDependencies"}, {"workspace": True}, {"link": True}):
        for ev, body, opts in (
                ("install", "kill -TERM $$", "--foreground-scripts"),
                ("dependencies", "kill -TERM $$", "--foreground-scripts"),
                ("preinstall", FAIL, "--foreground-scripts"),
                ("install", "echo file > marker; exit 8", ""),
                ("postinstall", FAIL, ""),
                ("dependencies", FAIL, ""),
                ("install", "exit 7", "--script-shell=sh"),
                ("install", "exit 7", "--install-strategy=linked"),
                ("preinstall", "exit 7", "--install-strategy=linked --foreground-scripts"),
                ("install", "exit 7", "--install-strategy=linked --ignore-scripts")):
            root = ev in ROOT
            remove = not root and "dependency" in shape
            status = -15 if "kill" in body else 0 if remove or "--ignore-scripts" in opts else 1
            retained = bool(status and not root and (shape.get("link") or
                (shape.get("workspace") and "--install-strategy=linked" not in opts)))
            yield example(f"{cmd} --loglevel=info {opts}", body, ev, **shape), status, retained, root


def matrix():
    for cmd in ("reify", "prune"):
        yield from sample(cmd)
        yield from dependent(cmd)
        for shape in ({}, {"link": True}, {"workspace": True}, {"locked": True}):
            for event in ("preinstall", "install", "postinstall", *ROOT):
                for flags in ("--quiet", "--loglevel=info --colors", "--foreground-scripts --loglevel=info",
                              "--loglevel=silent", "--foreground-scripts --colors --loglevel=info"):
                    root = event in ROOT
                    c = example(f"{cmd} {flags}", FAIL, event, **shape)
                    linked = shape.get("workspace") or shape.get("link")
                    fresh = not root and bool(linked)
                    yield c, 1, fresh, root
                    if fresh:
                        yield replace(c, links={"project/node_modules/p": "../p"}), 1, False, root
        for flag in ("--loglevel=info", "--loglevel=info --foreground-scripts", "--quiet"):
            extra = f"{cmd} {flag} {BYPASS} --offline"
            for event in ("install", "postinstall", "preinstall"):
                c = dcase(extra + " --install-strategy=linked", add=True, text=True, scripts={},
                          r={"scripts": {event: FAIL}})
                yield c, 1, False, False
            for event in ROOT:
                c = dcase(extra + " " + SHELL, text=True, scripts={}, r={"scripts": {event: TRACE}})
                yield c, 1, False, True
            for kind in ("dependencies", "optionalDependencies"):
                for ev in ("preinstall", "install", "postinstall"):
                    # The helper appends the same grant and offline flag. Exercise
                    # the raw repeated boolean representation here as well.
                    c = example(extra, "echo file > marker; exit 91", ev, dependency=kind, locked=True)
                    yield c, int(kind != "optionalDependencies"), False, False
            yield example(extra, FAIL, "prepare", workspace=True), 1, True, False


def online_cases():
    for cmd in ("reify", "prune"):
        for opts in ("", "--foreground-scripts", "--colors", "--loglevel=silent"):
            for kind in ("dependencies", "optionalDependencies"):
                for name in ("install", "preinstall", "postinstall", "dependencies"):
                    root = name in ROOT
                    child = package(scripts={name: FAIL} if not root else {"install": TRACE})
                    app = {"name": "app", "version": "1.0.0", kind: {"p": "^1"},
                           "scripts": {name: FAIL} if root else {"dependencies": TRACE}}
                    c = Case(f"{cmd} --loglevel=info {opts} {BYPASS} --no-audit", files=files({"": app}))
                    yield (c, route(child)), int(root or kind != "optionalDependencies"), False, root


def frames(npm, kind, colors, ticks):
    def dependency(pkg):
        name = f"\x1b[4m{pkg}\x1b[24m" if colors else pkg
        return f"{npm}/node_modules/{name}"

    def js(line):
        return "    at " + line

    def internal(line):
        return ("\x1b[90m" + js(line) + "\x1b[39m") if colors else js(line)

    root = npm/"workspaces/arborist/lib"
    if kind == "shell":
        return [internal("ChildProcess._handle.onexit (node:internal/child_process:287:19)"),
                internal("onErrorNT (node:internal/child_process:525:16)"),
                internal("process.processTicksAndRejections (node:internal/process/task_queues:90:21)")]
    if kind == "termination":
        return [js(f"{root}/arborist/reify.js:336:39"),
                js(f"process.<anonymous> ({root}/signal-handling.js:53:5)"),
                internal("process.emit (node:events:514:28)")]
    spawn = dependency("@npmcli/promise-spawn") + "/lib/index.js"
    run = dependency("@npmcli/run-script") + "/lib"
    stack = [js(f"promiseSpawn ({spawn}:22:22)"), js(f"spawnWithShell ({spawn}:131:10)"),
             js(f"promiseSpawn ({spawn}:12:12)"), js(f"runScriptPkg ({run}/run-script-pkg.js:70:13)"),
             js(f"runScript ({run}/run-script.js:8:12)")]
    if kind == "root":
        stack.extend([js(f"{root}/arborist/reify.js:297:58"),
                      js(f"Object.start ({dependency('proc-log')}/lib/index.js:101:21)"),
                      js(f"Arborist.reify ({root}/arborist/reify.js:297:24)")])
        if ticks:
            stack.append(internal("process.processTicksAndRejections (node:internal/process/task_queues:104:5)"))
    else:
        limit = dependency("promise-call-limit") + "/dist/commonjs/index.js"
        stack.extend([js(f"{root}/arborist/rebuild.js:451:17"), js(f"run ({limit}:67:22)"),
                      js(f"{limit}:84:9"), js("new Promise (<anonymous>)"), js(f"callLimit ({limit}:35:69)")])
    return stack


def js_stack(npm, case, err, kind):
    # The root hook can start within or just after draining the nextTick
    # queue. In both cases require *both* complete, matching stacks.
    ticks = kind == "root" and b"node:internal/process/task_queues:104:5" in err
    for console in (False, True):
        colors = "--colors" in case.args and not console
        prefix = b"" if console else b"<pid> " + (b"\x1b[35merror\x1b[39m " if colors else b"error ")
        stack = b"".join(b"\n" + prefix + line.encode() for line in frames(npm, kind, colors, ticks)) + b" {\n"
        if err.count(stack) != 1:
            raise AssertionError((kind, case.args, stack, err))
        err = err.replace(stack, b" {\n")
    return err


def inspect(npm, root, cases, observed):
    counts = Counter()
    for i, c, raw, a, b in observed:
        _, status, retained, project = cases[i]
        if status != a[0] or status != b[0]:
            raise AssertionError((i, c.args, a[0], b[0], status, root))
        err = a[2]
        if status == 0 or (status < 0 and project) or "--loglevel=silent" in c.args:
            kind = "direct"
        else:
            if SHELL in c.args:
                kind = "shell"
            elif status < 0 and "optionalDependencies" in c.files["project/package.json"]:
                kind = "termination"
            else:
                kind = "root" if project else "child"
            err = js_stack(npm, c, err, kind)
        issues = compare((status, a[1], err, a[3]), b)
        expected = [("project/node_modules", ("dir",), None),
                    ("project/node_modules/p", ("link", "../p"), None)] if retained else []
        if issues != expected or any(k == "http" for k, _, _ in raw):
            raise AssertionError((i, c.args, kind, issues, expected, root))
        if c.links and b[3].get("project/node_modules/p") != ("link", "../p"):
            raise AssertionError(("lost existing link", i, c.args, root))
        if project and "project/node_modules/.package-lock.json" not in b[3]:
            raise AssertionError(("lost committed changes", i, c.args, root))
        counts["link rollback" if retained else kind] += 1
    if sum(counts.values()) != len(cases):
        raise AssertionError((counts, len(cases)))
    return counts


def check_rejections(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="rejections-", dir=dest))
    cases = list(matrix())
    counts = inspect(npm, root, cases, collect(npm, root/"local", [row[0] for row in cases]))
    net = list(online_cases())
    counts.update(inspect(npm, root, net, online(npm, root/"web", [row[0] for row in net],
                                               normalizer(npm, Reification))))
    print(f"Arborist rejection: {dict(counts)}. Raw results at {root}.")
