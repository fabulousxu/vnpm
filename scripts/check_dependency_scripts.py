"""Arborist reify/rebuild and test/lib/commands/{install,ci,update,prune,
dedupe,uninstall}.js. All programs and archives are authored here. Network
access is limited to the per-test loopback registry or denied entirely."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_archive import package_bytes
from check_cli import Case, worker_count
from check_ls import files
from check_rebuild_scripts import EVENTS, META, TRACE, pkg
from check_reify import pair
from check_registry_cli import check_registry_cases

ALLOW = {"file:p": True, "file:p.tgz": True}
DENY = {"file:p": False, "file:p.tgz": False}
LATE_LINK = ["prune --strict-allow-scripts", "rm z --strict-allow-scripts", "dedupe --strict-allow-scripts"]


def dcase(cmd="i", policy=None, *, link=False, workspace=False, add=False, scripts=None,
          extra=None, data=None, dependency="dependencies", p=None, r=None, text=False,
          locked=False, custom=None, **kw):
    child = p or pkg("p", TRACE)
    if scripts is not None:
        child["scripts"] = scripts
    ref = "file:p" if link else "file:p.tgz"
    app = {"name": "app", "version": "1.0.0"}
    if not add and not workspace:
        app[dependency] = {"p": ref}
    if workspace:
        app["workspaces"] = ["p"]
    if policy is not None:
        app["allowScripts"] = policy
    app.update(r or {})
    tree = files({"": app})
    if link or workspace:
        tree.update(files({"p": child}))
        if extra:
            tree.update({"project/p/"+k: v for k, v in extra.items()})
    else:
        tree["project/p.tgz"] = package_bytes(child, extra=extra)
    if locked:
        nodes = {"": {k: v for k, v in app.items() if k not in ("scripts", "allowScripts")}}
        if link or workspace:
            nodes.update({"node_modules/p": {"resolved": "p", "link": True},
                          "p": {"version": child.get("version"), "hasInstallScript": True}})
        else:
            nodes["node_modules/p"] = {"version": child.get("version"), "resolved": ref, "hasInstallScript": True}
        if custom:
            nodes["node_modules/p"].update(custom)
        tree["project/package-lock.json"] = json.dumps({
            "name": "app", "version": "1.0.0", "lockfileVersion": 3, "requires": True, "packages": nodes})
    tree.update(data or {})
    return Case(cmd+" --no-audit"+("" if text else " --json"), files=tree, env={"UV_THREADPOOL_SIZE": "1"}, **kw)


def access_cases():
    for kw in [{}, {"link": True}, {"workspace": True}, {"locked": True}, {"link": True, "locked": True}]:
        for cmd in ["i", "i --foreground-scripts", "i --ignore-scripts", "i --strict-allow-scripts", "i --dry-run",
                          "i --package-lock-only", "ci", "ci --foreground-scripts", "up", "prune", "dedupe"]:
            for policy in [None, {"p": True}, ALLOW, DENY]:
                yield dcase(cmd, policy, **kw)
    for kw in [{}, {"link": True}, {"workspace": True}]:
        for cmd in ["i --silent", "i --omit=dev", "i --omit=optional", "i --no-bin-links",
                          "i --strict-allow-scripts --dangerously-allow-all-scripts",
                          "i --strict-allow-scripts --ignore-scripts", "i --allow-scripts=p",
                          "i --color=always", "i --strict-allow-scripts --color=always",
                          "i --strict-allow-scripts --dry-run", "i --strict-allow-scripts --package-lock-only",
                          "up --strict-allow-scripts", "prune --strict-allow-scripts", "rm z --strict-allow-scripts",
                          "dedupe --strict-allow-scripts", "find-dupes", "it --if-present",
                          "i --strict-allow-scripts --foreground-scripts", "i --ignore-scripts --dangerously-allow-all-scripts"]:
            for policy in [None, ALLOW, DENY]:
                # Mandatory fresh-directory failure cases are checked by link_rollback below.
                dirs = ("project/node_modules",) if cmd in LATE_LINK and kw.get("link") and policy is None else ()
                yield dcase(cmd, policy, dirs=dirs, **kw)
        for policy in [None, ALLOW, DENY, {"p@^1": True, "x@latest": False}, {"file:p":0}]:
            for cmd in ["i", "i --foreground-scripts", "i --color=always", "i --loglevel=error"]:
                yield dcase(cmd, policy, text=True, **kw)
        for flag in ["", "--ignore-scripts", "--dry-run", "--strict-allow-scripts"]:
            yield dcase("i "+flag, None, p=pkg("p", allowScripts={"q": True}), **kw)
    for kw in [{}, {"link": True}]:
        for dependency, cmd, policy in product(
                    ["devDependencies", "optionalDependencies", "dependencies"],
                    ["i", "i --omit=dev", "i --omit=optional", "i --strict-allow-scripts", "i --foreground-scripts"],
                    [None, ALLOW]):
            yield dcase(cmd, policy, dependency=dependency, scripts={"install": META}, **kw)
        for cmd in ["i", "i --foreground-scripts", "i --ignore-scripts", "i --strict-allow-scripts"]:
            for rc, policy in [("allow-scripts=file:p,file:p.tgz", None), ("allow-scripts=file:p", DENY),
                                 ("allow-scripts=unknown@latest", None), ("allow-scripts=file:p.tgz", ALLOW)]:
                yield dcase(cmd, policy, data={"project/.npmrc": rc+"\n"}, **kw)


def change_cases():
    events = ["preinstall", "predependencies", "dependencies", "postdependencies", "install", "postinstall", "prepare"]
    for kw in [{}, {"link": True}, {"workspace": True}]:
        for cmd, fail in product(
                        ["i", "i --foreground-scripts", "i --ignore-scripts", "i --dry-run", "i --package-lock-only", "up", "prune"],
                        ["", "dependencies"]):
            scripts = {k: 'echo "$npm_package_name:$npm_lifecycle_event:$npm_command" >> deps'+
                        ('; echo fail; exit 6' if k==fail else '') for k in events}
            yield dcase(cmd, ALLOW, r={"scripts": scripts}, **kw)
    for cmd in ["i", "i --foreground-scripts", "i --ignore-scripts", "i --dry-run", "i --package-lock-only"]:
        for event in ["predependencies", "dependencies", "postdependencies"]:
            yield dcase(cmd, r={"scripts": {event: "test -f node_modules/.package-lock.json; echo here > deps; echo err >&2; exit 12"}})
        yield dcase(cmd, r={"scripts": {k: "echo wrong >> calls" for k in events[1:4]}}, add=True)
        yield dcase(cmd, r={"scripts": {k: "echo removed >> calls" for k in events[1:4]}}, add=True,
                          data=files({"node_modules/z": {"name": "z", "version": "1.0.0"}}))


def failure_cases():
    for cmd, kind, event in product(["i", "i --foreground-scripts", "i --ignore-scripts", "i --no-bin-links",
                                           "i --dry-run", "i --package-lock-only", "up", "ci", "ci --foreground-scripts"],
                                         ["dependencies", "optionalDependencies"], ["preinstall", "install", "postinstall"]):
        scripts = {k: TRACE+('; echo out; echo err >&2; exit 11' if k==event else '') for k in EVENTS}
        yield dcase(cmd, ALLOW, scripts=scripts, locked=cmd.startswith("ci"), dependency=kind)
    for cmd in ["i", "i --foreground-scripts", "i --script-shell=/nonexistent-vnpm-test", "i --foreground-scripts --script-shell=/nonexistent-vnpm-test"]:
        for sig in ["PIPE", "TERM"]:
            yield dcase(cmd, ALLOW, scripts={"install": "kill -"+sig+" $$"})
    for cmd in ["i", "i --foreground-scripts", "i --strict-allow-scripts", "i --ignore-scripts"]:
        for policy in [None, DENY, ALLOW]:
            yield dcase(cmd, policy, link=True, dependency="optionalDependencies", scripts={"install": "echo started > calls; exit 6"})


def bins_cases():
    for kw in [{}, {"link": True}, {"workspace": True}]:
        for flags, policy in product(["", " --foreground-scripts", " --ignore-scripts", " --no-bin-links",
                                            " --strict-allow-scripts", " --dangerously-allow-all-scripts"], [None, ALLOW, DENY]):
            child = pkg("p", bin={"demo": "tool"})
            scripts = {k: 'if test -L "$INIT_CWD/node_modules/.bin/demo"; then x=linked; else x=none; fi; '
                         'echo "$npm_lifecycle_event=$x" >> calls' for k in EVENTS}
            key = "tool" if kw else "package/tool"
            yield dcase("i"+flags, policy, p=child, scripts=scripts, extra={key: "#!/bin/sh\r\nexit 4\n"}, **kw)
    for flags, policy in product(["", " --foreground-scripts", " --ignore-scripts", " --strict-allow-scripts"],
                                          [None, ALLOW, DENY]):
        for link in [True, False]:
            fake = "node_modules/.bin/node-gyp"
            c = dcase("i"+flags, policy, scripts={}, link=link, extra={("binding.gyp" if link else "package/binding.gyp"): "{}"},
                      data={fake: '#!/bin/sh\necho "$1:$npm_lifecycle_event" > calls\n'}, executable=(fake,))
            yield c


def payload_cases():
    from check_install_bundles import bundler, bundle_fixture
    for flags, policy in product(["", " --foreground-scripts", " --ignore-scripts", " --strict-allow-scripts",
                    " --no-rebuild-bundle", " --dangerously-allow-all-scripts", " --dangerously-allow-all-scripts --foreground-scripts"],
                    [None, {"b": True, "file:p.tgz": True}, {"b": True}, {"file:p.tgz": False}]):
        app = {"name": "app", "version": "1.0.0", "dependencies": {"p": "file:p.tgz"}}
        if policy is not None: app["allowScripts"] = policy
        data = bundle_fixture({"b": pkg("b")}, pkg=bundler(scripts={"install": TRACE}), root=app)
        yield Case("i"+flags+" --no-audit --json", files=data)


def signals():
    for cmd, sig in product(["i", "i --foreground-scripts", "i --foreground-scripts --color=always"],
                                    ["INT", "TERM", "PIPE", "HUP", "USR2"]):
        for dep in ["optionalDependencies", "dependencies"]:
            yield dcase(cmd, ALLOW, scripts={"install": "kill -"+sig+" $$"}, dependency=dep)


def lock_cases():
    for cmd, mark, policy in product(
                    ["i", "i --foreground-scripts", "i --ignore-scripts", "i --dry-run", "i --package-lock-only",
                        "ci", "ci --foreground-scripts", "ci --strict-allow-scripts"],
                    [True, False], [None, ALLOW, DENY]):
        yield dcase(cmd, policy, locked=True, custom={"hasInstallScript": mark},
                    data={"project/node_modules/.package-lock.json": "{}", "project/node_modules/other/old": "old"})
    for flags, kind in product(["", " --foreground-scripts", " --strict-allow-scripts", " --ignore-scripts"],
                                        ["", " --no-save", " --package-lock-only"]):
        for source in ["./p", "./p.tgz"]:
            for policy in [None, ALLOW, DENY]:
                yield dcase("i "+source+kind+flags, policy, link=source=="./p", add=True)


def global_cases():
    for pkg_path, flag in product(["./p", "./p.tgz"], ["", " --foreground-scripts", " --strict-allow-scripts",
                                  " --dry-run", " --ignore-scripts", " --dangerously-allow-all-scripts"]):
        for policy in ["", " --allow-scripts=p", " --allow-scripts=file:p", " --allow-scripts=file:p.tgz"]:
            yield dcase("i -g "+pkg_path+flag+policy, ALLOW, link=pkg_path=="./p", add=True, dirs=("prefix/lib",))
            if not flag:
                yield dcase("i -g "+pkg_path+flag+policy, ALLOW, link=pkg_path=="./p", add=True, text=True, dirs=("prefix/lib",))


def registry_cases():
    from check_install_registry import package, route, lock
    for flags, policy in product(
                ["i", "i --foreground-scripts", "i --ignore-scripts", "i --strict-allow-scripts",
                    "i --dry-run", "i --package-lock-only", "i --no-save", "i --dangerously-allow-all-scripts",
                    "up", "ci", "ci --foreground-scripts", "ci --strict-allow-scripts"],
                [None, {"p": True}, {"p": False}, {"p@1.0.0": True}, {"p@1.0.0": False, "p": True}, {"p@2.0.0": True}]):
        for alias in [False, True]:
            pkg = package(scripts={k: META for k in EVENTS})
            deps = {"alias": "npm:p@^1"} if alias else {"p": "^1"}
            data = lock(pkg=pkg, deps=deps) if flags.startswith("ci") else {}
            if data:
                key = "project/package-lock.json"
                lk = json.loads(data[key])
                child = lk["packages"].pop("node_modules/p")
                child.pop("scripts")
                child["hasInstallScript"] = True
                if alias: child["name"] = "p"
                lk["packages"]["node_modules/"+("alias" if alias else "p")] = child
                data[key] = json.dumps(lk)
            r = {"name": "app", "version": "1.0.0", "dependencies": deps}
            if policy is not None: r["allowScripts"] = policy
            data.update(files({"": r}))
            yield Case(flags+" --no-audit --json", files=data), route(pkg)
    for flags, policy in product(["i p", "i p --foreground-scripts", "i p --strict-allow-scripts", "i p --ignore-scripts",
                                          "i p -O", "i p --dry-run"], [{}, {"p": True}, {"p": False}]):
        for body in ["echo ok > calls", "echo bad; echo err >&2; exit 7"]:
            pkg = package(scripts={"install": body})
            r = {"name": "app", "version": "1.0.0", "allowScripts": policy}
            yield Case(flags+" --no-audit --json", files=files({"": r})), route(pkg)


def link_rollback(npm, binary, isolated_env):
    # In the late strict check npm leaves an empty parent behind. On a
    # failed link build it leaves the new link itself. vnpm also undoes the
    # mkdir and link, retaining effects inside the existing source directory.
    strict = [dcase(command, link=True) for command in LATE_LINK]
    failed = [
        dcase("i"+flags, ALLOW, workspace=workspace, link=not workspace,
              scripts={"install": "echo mark > calls; echo bad >&2; exit 9"})
        for workspace, flags in product([False, True], ["", " --foreground-scripts"])
    ]
    for i, case in enumerate(strict+failed):
        a, b = pair(npm, binary, isolated_env, case, f"script-reject-{i}")
        if a[:3] != b[:3] or a[0] != (1 if i < len(strict) else 9):
            raise AssertionError((i, case, a, b))
        extra = {"project/node_modules": ("dir",)}
        if i < len(strict):
            if b"ESTRICTALLOWSCRIPTS" not in a[2] or "project/p/calls" in b[3]:
                raise AssertionError(("strict refusal", i, a, b))
        else:
            extra["project/node_modules/p"] = ("link", "../p")
            if b[3].get("project/p/calls") != ("file", 0o644, b"mark\n"):
                raise AssertionError(("script marker", i, b))
        if (extra.keys() & b[3].keys() or a[3] != {**b[3], **extra} or "project/package-lock.json" in b[3]
                or any(".vnpm-" in k for k in b[3])):
            raise AssertionError(("transaction not restored", i, case, a, b))
    print(f"Install link rollback: {len(strict)+len(failed)} separately checked differences.")


def cases():
    yield from access_cases()
    yield from change_cases()
    yield from failure_cases()
    yield from bins_cases()
    yield from payload_cases()
    yield from signals()
    yield from lock_cases()
    yield from global_cases()


def check_dependency_scripts(npm, binary, isolated_env):
    data = list(cases())

    def compare(item):
        i, case = item
        a, b = pair(npm, binary, isolated_env, case, f"script-reify-{i}")
        if a != b:
            raise AssertionError((i, case, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(data)))
    print(f"Dependency scripts: {len(data)} CLI cases match (exit, streams, files and lock metadata).")
    link_rollback(npm, binary, isolated_env)
    check_registry_cases("dependency_scripts", list(registry_cases()), npm, binary, isolated_env)
