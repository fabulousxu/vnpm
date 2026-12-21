"""Standalone scripts only. Each fixture writes an event record in its own cwd."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
import itertools
import json
from pathlib import Path
import tempfile

from check_arborist_policy import ROOT, BYPASS
from check_arborist_reify import collect, Reification
from check_arborist_ideal import online
from check_arborist_log import normalizer
from check_cli import Case, worker_count
from check_fetch import normalize_cache
from check_ls import files
from tree_doctor import compare, run
from check_dependency_scripts import dcase, ALLOW, DENY, TRACE, META, EVENTS
from check_install_registry import package, route
from reference import BIN


ENV = """printf '%s\\n' "$npm_lifecycle_event|$npm_command|$INIT_CWD|$npm_execpath|$npm_config_user_agent|$COLOR|$npm_config_ignore_scripts|$npm_config_prefix|$NODE_ENV|$npm_package_name|$npm_package_json|$npm_package_config_alpha|$npm_package_engines_node|$NODE_PATH|$PWD" >> environment"""
STREAMS = 'echo "$npm_lifecycle_event"; echo "stderr:$npm_lifecycle_event" >&2; ' + TRACE


def fixture(cmd, body=TRACE, root=TRACE, policy=None, **kw):
    scripts = {event: body for event in EVENTS}
    roots = {event: root for event in ROOT}
    # Marker for the additional linked root build under explicit bypass.
    roots.update({ev: "echo unexpected >> root-install" for ev in EVENTS})
    return dcase(cmd + " --offline", policy, scripts=scripts, r={"scripts": roots}, text=True, **kw)


SHAPES = ({}, {"link": True}, {"workspace": True}, {"locked": True}, {"link": True, "locked": True})


def samples():
    for cmd in ("reify", "prune"):
        for shape in SHAPES:
            for flags in ("", "--foreground-scripts", BYPASS, BYPASS + " --foreground-scripts",
                          BYPASS + " --ignore-scripts", "--dry-run", "--package-lock-only"):
                yield fixture(f"{cmd} --loglevel=info {flags}", META, **shape)
            for mode in ("--quiet", "--loglevel=error", "--loglevel=notice", "--loglevel=silent",
                         "--loglevel=info --colors", "--loglevel=verbose"):
                for foreground in ("", "--foreground-scripts"):
                    yield fixture(f"{cmd} {mode} {BYPASS} {foreground}", STREAMS, STREAMS, **shape)
            for flags in ("", "--foreground-scripts", "--ignore-scripts", "--dry-run", "--no-save",
                          "--install-strategy=linked", "--install-strategy=nested", "--package-lock-only"):
                for custom in (False, True):
                    child = package(config={"alpha": 42}, engines={"node": "*"})
                    case = fixture(f"{cmd} {BYPASS} {flags} --loglevel=info", ENV, ENV, p=child, **shape)
                    if custom:
                        yield replace(case, env={**case.env, "INIT_CWD": "/fixture/original",
                            "npm_config_user_agent": "custom caller", "COLOR": "mycolor",
                            "npm_execpath": "/fixture/no-such-executable", "npm_command": "outside",
                            "NODE_ENV": "fromenv", "NODE_PATH": "/fixture/no_modules"})
                    else:
                        yield case
        for dep, opts in itertools.product(
                ("dependencies", "devDependencies", "optionalDependencies", "peerDependencies"),
                ("", "--foreground-scripts", "--omit=dev", "--omit=peer", "--omit=optional",
                 "--install-strategy=linked", "--no-bin-links", "--no-package-lock")):
            yield fixture(f"{cmd} {BYPASS} --loglevel=info {opts}", META, META, dependency=dep)
        for policy in (None, ALLOW, DENY):
            for opt in ("", "--ignore-scripts", "--allow-scripts=p", BYPASS, "--allow-scripts=file:p"):
                for kw in SHAPES:
                    yield fixture(f"{cmd} {opt} --loglevel=info", TRACE, TRACE, policy, **kw)


def root_hooks():
    for cmd in ("reify", "prune"):
        for options in ("", "--foreground-scripts", "--ignore-scripts", "--package-lock-only",
                        "--dry-run", "--no-bin-links", "--strict-allow-scripts"):
            for shape in ({"add": True}, {}, {"locked": True}, {"workspace": True}, {"link": True}):
                yield dcase(f"{cmd} --offline --install-strategy=linked {BYPASS} --loglevel=info {options}",
                            r={"scripts": {k: META for k in (*EVENTS, *ROOT)}}, scripts={}, text=True, **shape)


def web_hooks():
    for cmd in ("reify", "prune"):
        for shape in ("dependencies", "optionalDependencies", "devDependencies"):
            for options in ("", "--ignore-scripts", "--dry-run", "--package-lock-only", BYPASS,
                            BYPASS+" --foreground-scripts", BYPASS+" --omit=dev", BYPASS+" --omit=optional"):
                for body in (META, STREAMS):
                    root = {"name": "app", "version": "1.0.0", shape: {"p": "^1"},
                            "scripts": {k: body for k in ROOT}}
                    child = package(scripts={k: body for k in EVENTS})
                    test = Case(f"{cmd} --no-audit --loglevel=info {options}",
                                files=files({"": root}), env={"UV_THREADPOOL_SIZE": "1"})
                    yield test, route(child)


def safety():
    for cmd in ("reify", "prune"):
        for shape in ({}, {"link": True}, {"add": True}):
            for layout in ("", "--install-strategy=linked"):
                for value in ("0", "null", "no", "unexpected"):
                    yield fixture(f"{cmd} --loglevel=info {BYPASS}={value} {layout}", **shape)


def race_records(err):
    """Two actual siblings may finish in either order. Validate both complete
    records in-place, including event, code, signal and phase boundaries."""
    lines = err.splitlines(keepends=True)
    first = next(i for i, line in enumerate(lines) if line.startswith(b"<pid> info run "))
    for phase, event in enumerate((b"preinstall", b"install", b"postinstall")):
        i = first + 4*phase
        app, dep = (b"<pid> info run " + pkg + b"@1.0.0 " + event + b" " for pkg in (b"app", b"p"))
        if not lines[i].startswith(app + b"undefined ") or not lines[i+1].startswith(
                (dep + b"node_modules/.store/", dep + b"p ")):
            raise AssertionError((event, err))
        ok = b"{ code: 0, signal: null }\n"
        pair = [app + ok, dep + ok]
        if lines[i+2:i+4] not in (pair, pair[::-1]):
            raise AssertionError((event, err))
        lines[i+2:i+4] = pair
    return b"".join(lines)


def concurrent(case):
    return ("--install-strategy=linked" in case.args and "--foreground-scripts" not in case.args
            and "workspaces" not in json.loads(case.files["project/package.json"]))


def safety_check(npm, dest, item):
    """Check each ambiguous input against JS with explicit booleans at
    the very same path. Keep both originals, including the option print."""
    i, case = item
    raw = case.args.split(BYPASS + "=")[1].split()[0]
    enabled = raw != "null"
    value = repr(raw) if enabled else "null"
    js, lean = controls_for(npm, dest, i, case, BYPASS + "=" + raw, value, enabled, False)
    app = json.loads(case.files["project/package.json"])
    should_differ = enabled and ("dependencies" in app or "--install-strategy=linked" in case.args)
    if (js != lean) != should_differ or any(k.endswith(("/root-install", "/p/calls")) for k in lean[3]):
        raise AssertionError((case.args, should_differ, dest / str(i)))
    return should_differ


def repetitions():
    for cmd in ("reify", "prune"):
        for shape in ({}, {"link": True}):
            flags = ("true", "false", "0", "null")
            for values in itertools.product(flags, repeat=2):
                tokens = " ".join(BYPASS + "=" + v for v in values)
                yield fixture(f"{cmd} --loglevel=info {tokens}", **shape), tokens, values
            for other in (BYPASS, "--no-dangerously-allow-all-scripts", BYPASS + "=true"):
                tokens = f"{BYPASS} {other} {BYPASS}"
                values = ("true", "false" if other.startswith("--no-") else "true", "true")
                yield fixture(f"{cmd} --loglevel=info {tokens}", **shape), tokens, values


def repeated_check(npm, dest, item):
    i, (case, tokens, values) = item
    permit = all(v == "true" for v in values)
    printed = ", ".join("'0'" if v == "0" else v for v in values)
    js, lean = controls_for(npm, dest, i, case, tokens, f"[ {printed} ]", True, permit)
    for actual, grant in ((js, True), (lean, permit)):
        if any(k.endswith("/p/calls") for k in actual[3]) != grant:
            raise AssertionError((i, case.args, grant, dest))
    if (js == lean) != permit:
        raise AssertionError((case.args, permit, dest))
    return permit


def controls_for(npm, dest, i, case, tokens, value, enabled, permit):
    target = dest / str(i)
    base = ["node", "--no-global-search-paths", npm/"workspaces/arborist/bin/index.js"]
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        path = Path(td) / "fixture"

        def execute(c, cli, name):
            result = run(c, path, cli)
            result.archive(target / name)
            status, out, err, snapshot = Reification(result).normalize()
            if status:
                raise AssertionError((c, name, status, err))
            if any("/_cacache/index-v5/" in k for k in snapshot):
                snapshot = normalize_cache(snapshot, target/name/"index", result.start//10**6,
                                           result.end//10**6, pacote=True, audit=True)
            return status, out, err, snapshot

        results = []
        for side, grant, cli in [("js", enabled, base), ("lean", permit, [BIN/"vnpm-arborist"])]:
            actual = execute(case, cli, side)
            flag = str(grant).lower()
            ref = replace(case, args=case.args.replace(tokens, BYPASS + "=" + flag))
            control = execute(ref, base, side + "-control")
            before = f"  dangerouslyAllowAllScripts: {flag},\n".encode()
            after = f"  dangerouslyAllowAllScripts: {value},\n".encode()
            if control[2].count(before) != 1 or actual[2].count(after) != 1:
                raise AssertionError((i, control[2], actual[2]))
            expected = control[2].replace(before, after)
            observed = actual[2]
            if grant and concurrent(case) and "dependencies" in json.loads(case.files["project/package.json"]):
                expected, observed = race_records(expected), race_records(observed)
            issues = compare((0, control[1], expected, control[3]), (0, actual[1], observed, actual[3]))
            if issues:
                raise AssertionError((i, side, case.args, issues, target))
            results.append(actual)
        return results


def check_hooks(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="hooks-", dir=dest))
    local = list(samples())
    races = [i for i,c in enumerate(local) if concurrent(c)]
    controls = [replace(local[i], args=local[i].args+" --foreground-scripts") for i in races]
    tests = [*local, *root_hooks(), *controls]
    web = list(web_hooks())
    for i,c,issues,a,b in collect(npm, root/"local", tests):
        if i in races:
            issues = compare((a[0], a[1], race_records(a[2]), a[3]),
                             (b[0], b[1], race_records(b[2]), b[3]))
        if issues or a[0] or b[0]:
            raise AssertionError((i, c.args, issues, a[0], b[0], root))
    for i,c,issues,a,b in online(npm, root/"web", web, normalizer(npm, Reification)):
        if issues or a[0] or b[0]:
            raise AssertionError((i, c.args, issues, a[0], b[0], root))
    guards, repeats = list(safety()), list(repetitions())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        differences = sum(pool.map(lambda item: safety_check(npm, root/"safety", item), enumerate(guards)))
        grants = sum(pool.map(lambda item: repeated_check(npm, root/"repeated", item), enumerate(repeats)))
    print(f"Arborist scripts: {len(tests) - len(races)} local, {len(web)} registry, "
          f"{len(races)} pairs of concurrent jobs, {len(guards)} bypass checks "
          f"({differences} intentional refusals), {len(repeats)} repetitions ({grants} grants). "
          f"Raw results at {root}.")
